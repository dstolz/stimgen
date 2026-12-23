# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

A MATLAB toolbox (R2021a+) for auditory stimulus generation, playback, and speaker/microphone
calibration, deliberately kept free of any dependency on a host application. Requires Signal
Processing Toolbox; Audio Toolbox only for sound-card playback/preview.

## Working in this repo

There is no build. `tests/` holds a `matlab.unittest` suite for the GUI-free, hardware-free
code (level scale, weighting, band and meter arithmetic, serialization, variants, ongoing
backgrounds, logging, the tooltip catalog, and the calibration engine against
`documentation/tools/SimRigAdapter.m`);
`.github/workflows/tests.yml` runs it in CI on pushes to `main` and on pull requests. GUIs and
real hardware are still verified by running them. See `tests/README.md`.

```matlab
addpath('C:\src\stimgen')   % the ROOT, never +stimgen itself (MATLAB resolves it as a package)

results = runtests('tests');                                     % from the root
t = stimgen.Tone; t.Frequency = 4000; t.update_signal; t.plot   % smoke test
stimgen.StimPlayer                        % bank editor/player (offline = speaker preview only)
stimgen.calibration.CalibrationGui        % offline: inspect/load a .esgc
stimgen.SpotCheck                         % offline: load/inspect a stimulus; Run needs an adapter

p = stimgen.Patch.preset("PulsedTone"); p.update_signal; p.plot % composable stimulus
stimgen.PatchEditor(p)                    % drag-and-drop graph editor
```

After editing a classdef, MATLAB caches the old definition. `clear classes` (or restart) before
re-testing, otherwise changes appear not to take effect.

`.esgc` files are gitignored — they are calibration output written during local testing. So are
`.wav`/`.flac` files, except fixtures under `tests/`.

Commit messages follow Conventional Commits (`docs:`, `feat:`, …).

## Architecture

Three subsystems, plus two abstract seams that keep the package standalone, plus one tool
that spans them.

**Stimulus generation** — `stimgen.StimType` (abstract, in `@StimType/`) plus concrete subclasses
as loose `.m` files in `+stimgen/`: `Tone`, `Noise`, `AM`, `AMnoise`, `AttackModNoise`, `FMtone`,
`SweptSine`, `ClickTrain`, `TORC`, `DMR`, `SoundFile`, `ContinuousTone`, `ContinuousNoise`, and the background modulations `BackgroundAM`,
`BackgroundGap`, `BackgroundFM` (abstract base `stimgen.BackgroundModulation` in
`@BackgroundModulation/`). The base class owns level/duration/gating/Fs, the
variant system, serialization, and GUI generation; subclasses only synthesize a waveform.
`SoundFile` is the exception that reads rather than synthesizes: it owns a catalog of sound files, uses a vectorizable
`FileIndex` as its variant axis, and derives `Duration` from the selected file.

**Composable stimuli** — `stimgen.Patch` (in `@Patch/`) is a StimType whose signal chain is a graph
of `stimgen.components` nodes, where a connection routes one node's output into another node's
*parameter*. That covers AM, FM, pulsed, gated and mixed stimuli without a class per combination.
`stimgen.PatchEditor` (in `@PatchEditor/`) is the drag-and-drop graph editor. See
`documentation/stimgen_Patch.md`. Its one structural trick is described under **Flattening** below.
**Ongoing backgrounds** — every `StimType` can be *embedded in* a sound a presenter plays
continuously (`Background` = `"None"`/`"Noise"`/`"Tone"`, `BackgroundLevel`, band or frequency,
loop duration, seed). stimgen defines and calibrates the background and never plays it
continuously itself; a presenter (MABR) reads three methods and renders
`y = G .* B(theta) + add`. `get_background()` returns the calibrated background — a seeded,
seamlessly loopable noise segment, or a tone's frequency and amplitude — built by
`stimgen.util.background_source` from a `stimgen.Noise`/`stimgen.Tone` on the stimulus's own
calibration. `get_embedding()` returns how this stimulus acts on it: `Signal` to add (every
ordinary class), or a `Gain` envelope / `Phase` deviation with nothing added (the
`BackgroundModulation` classes). `embedded_signal(pre,post)` is the reference render a
presenter's own is tested against. See `documentation/stimgen_Background.md`.

**Playback** — `stimgen.StimPlay` wraps a StimType with reps/ISI/selection order.
`stimgen.StimPlayer` (in `@StimPlayer/`) manages a bank of StimPlay objects, double-buffers audio
into hardware, and triggers from its own MATLAB timer.

**Continuous playback** — `stimgen.ContinuousTone`/`ContinuousNoise` mix `stimgen.continuous.Playable`
into their carrier superclass. They loop a seamless block and own their own sound-card stream via
`stimgen.continuous.Stream`. See `documentation/stimgen_continuous.md`; the rules that will bite you
are below.

**Calibration** — `stimgen.calibration.Engine` (in `+calibration/@Engine/`) does all measurement
math and owns `.esgc` save/load. `stimgen.StimCalibration` is a thin headless wrapper that
delegates every property to an Engine; it exists so `StimType` sees stable property names, and
it is the form a calibration takes once serialized. `stimgen.calibration.CalibrationGui` is the
one interactive front end — `StimCalibration` had a second window of its own, which was removed
so there is a single GUI to maintain.

The engine never draws. Gated by `ShowLivePlots`, it broadcasts a `LiveUpdate` event carrying a
`stimgen.calibration.LiveUpdate` payload for every measurement; `stimgen.calibration.LiveMonitor`
renders that stream, either into its own window or into axes a host GUI supplies (which is how
`CalibrationGui` embeds it). Failures never abort a sweep: MATLAB itself
catches listener errors (warning per notify), `emit_live_` guards payload construction — every
`calibrate_*` treats an error as an aborted run and discards the partial data — and
`LiveMonitor.update` latches its own render errors so a plotting bug is one log line, not a
per-measurement warning storm. The engine keeps no registry of monitors; a host that wants the
last record drawn outside a run calls `LiveMonitor.show_engine_state`. Progress (`Engine.RunProgress`,
observable) is published per measurement regardless of `ShowLivePlots`.

**Shaped filter** — `Engine.fit_shaped_filter(target, ...)` is an optional, iterative equalizer
toward a `stimgen.calibration.TargetShape` (low-pass, high-pass or band-pass; nothing else). It
measures the speaker with a chirp, designs an FIR, measures speaker+filter, and feeds the error
back until it is within tolerance; the result is `CalibrationData.shapedFilter` (`.esgc` schema 5),
a record of its own that never touches `CalibrationData.filter`. A stimulus opts in to it with
`StimType.OutputFilter = "shaped"` (default `"equalizer"`); see **One output filter view** below. `stimgen.calibration.FilterShaper` (in
`+calibration/@FilterShaper/`) is its window, opened from CalibrationGui's Tools menu with
`with_busy_state_` as its `RunGuard`, so one busy state and one Stop cover both windows. The fit
is shape-only (no LUT, no mic sensitivity) and atomic. It has two ways out that must stay
distinct: `Engine.cancel()` aborts and stores nothing; `Engine.finish_early()` (the window's Stop)
ends the loop after the measurement in progress and stores the best iteration so far.
`MaxCoefficients=N` turns one call into a search for the fewest taps up to N that pass
(`search_taps_`): each candidate is a whole inner fit with `Store=false`, the chosen one is stored
once, and `ShapedSearchActive_` keeps the inner fits from clearing a stop request that belongs to
the search. Its protection rules are in the method
help and must stay true: nothing is played above `MaxDriveVoltage` (checked in `capture_` before
every play), the filter is peak-referenced so it only attenuates, and `clamp_` is the one place
the boost/cut/no-boost limits are applied. The FIR itself comes from `Engine.arbmag_fir_`, which
`design_filter` also uses — do not write a second `designfilt('arbmagfir', ...)` call. See
`documentation/stimgen_FilterShaper.md`.

**Spot check** — `stimgen.SpotCheck` (in `@SpotCheck/`) spans all three: it plays a stimulus
through `Engine.play_and_capture`, wraps the microphone record in a `stimgen.CapturedSignal`
(a `StimType` that carries samples instead of synthesizing them), and hands it to
`StimInspector` for characterization. It reimplements no analysis; only the two plots that
compare the *pair* of waveforms live in its own window. `Engine.play_and_capture` and
`Engine.spl_from_volts` were added for it and are generally useful: the first is the
arbitrary-waveform acquisition, the second is the one public volts-to-dB-SPL conversion.
See `documentation/stimgen_SpotCheck.md`.

**Combination viewer** — `stimgen.CombinationViewer` (in `@CombinationViewer/`, a single
classdef file) draws every variant combination of one stimulus side by side, opened from
StimPlayer by `show_all_combinations` (Tools menu, `Ctrl+G`, toolbar). It generates on
`copy()`s — the source copied once with `VariantReselectOnUpdate` forced off, then one pinned
copy per combination via `set_variant_index` — so the bank item's active combination and
selection state are untouched, and it keeps those copies so Inspect opens the waveform on
screen. Each press opens a new window; StimPlayer tracks them in `CombinationViewers_` and
closes them with itself. See `documentation/stimgen_CombinationViewer.md`.

**Capture** — `StimPlayer.capture_stim` is the same acquisition from inside the bank editor:
it plays the selected combination through `CaptureAdapter` (an `HwAdapter`, or a function
returning one) or the host's calibration adapter, and opens the record in its own
`StimInspector`. Both tools build the record with `CapturedSignal.from_capture`, which copies
the calibration's `MicSensitivity` into it — the scale travels with the samples, never
through a live `StimCalibration` handle — along with the pre-stimulus silence
(`NoiseRecord`), what was asked for (`Request`) and the `Warnings`. The inspector reads any
`CapturedSignal` with a sensitivity in Pa/dB SPL. The sensitivity handed over must be a
*measured* one: `Engine.MicSensitivity` starts at a 1 V/Pa placeholder and can never be NaN,
so read `Engine.known_mic_sensitivity()` (NaN unless `MicSensitivityKnown`), which SpotCheck
does. The "measure it as it was calibrated" rule
is `stimgen.util.level_request` + `stimgen.util.level_as_calibrated`, shared by SpotCheck,
the capture and the inspector; do not re-derive it locally. A capture never touches the
bank: at a hardware rate the bank does not run at, the combination is regenerated on a
`copy()` with `VariantReselectOnUpdate` forced off (see *Reading a variant value* below).

### The two abstract seams — do not break these

`stimgen` never references a host-application type. All hardware coupling goes through:

- `stimgen.HardwareHost` — protocol load, connect/release, `setMode`, `findParameter`,
  `connectionState`, `calibrationAdapter`, and the optional `sampleRate` (concrete, returns
  NaN by default, so a host predating it still satisfies the contract). Consumed by
  `StimPlayer` and `CalibrationGui`.
- `stimgen.calibration.HwAdapter` — `sample_rate()` and `play_and_record(signal)`, plus a concrete
  `record(nSamples)` (silent `play_and_record` by default) that `calibrate_reference` uses so the
  reference step never drives the speaker, and concrete `full_scale()` / `input_range()` (NaN =
  unknown by default). The Engine judges excitation headroom against
  `min(MaxOutputVoltage, full_scale())` and response headroom against `input_range()`, falling back
  to `MaxOutputVoltage` for either when the adapter returns NaN, so an older adapter behaves as
  before. Consumed only
  by `Engine`. `WindowsSoundCardAdapter` is the one built-in implementation.

Both are optional at construction; omitting them puts the GUIs in offline mode where speaker
preview still works. New hardware support means a new `HwAdapter` subclass, never an edit inside
`Engine`.

## Conventions that will bite you

**Class-folder layout.** `@StimType/`, `@StimPlayer/`, `@StimCalibration/`, `@Engine/`, `@Patch/`,
`@PatchEditor/`, `+calibration/@CalibrationGui/` and `+calibration/@FilterShaper/` each hold one method per file, declared as signature-only lines in
the classdef (only constructors, destructors and property get/set methods stay inline). When adding
a method you must add both the file and its declaration. A trailing underscore
(`select_variant_index_`, `commit_cal_data_`) marks a private/protected helper; in `StimPlayer` and
`CalibrationGui` those are declared in a `methods (Access = private)` block. Local functions in a
method file share the class's access, so they may call private methods. A utility that needs no
object goes in the class's `private/` folder (`@CalibrationGui/private/` holds the row builders and
the parameter-dialog functions). Shared GUI plumbing lives outside both windows:
`stimgen.util.recent_paths` (Recent submenus, `PatchEditor`'s included) and `stimgen.calibration.SettingsDialog` (the Options
windows); report text for a measurement lives on `Engine` (`background_report`,
`conduction_delay_report`) next to `describe`.

**`update_signal` must guard the variant cycle.** Every subclass opens with:

```matlab
function update_signal(obj)
    if ~obj.variantCycleActive_
        obj.call_update_signal_with_variant_cycle_();
        return
    end
    ...
```

Inside the body, read vectorized properties through `obj.selected_value("Frequency")` — never
`obj.Frequency` directly, which may be a vector. `Fs`, `ApplyCalibration`, and `ApplyWindow` are
non-vectorizable (`is_non_vectorizable_property_`).

**Subclass defaults are prepended to the superclass constructor, never assigned after it.**
`StimType`'s constructor assigns `Name,Value` pairs in order, so whatever comes last wins. A
subclass therefore passes its own defaults ahead of `varargin`:

```matlab
obj = obj@stimgen.StimType('DisplayName', 'Click Train', 'Duration', 1, varargin{:});
```

Assigning `obj.Duration = 1` after the super call instead would silently overwrite a caller's
`stimgen.ClickTrain('Duration', 0.3)`. Names are matched exactly and only publicly settable
properties are accepted; anything else raises rather than being dropped.

**Signal pipeline order is normalize → calibrate → gate**, uniformly across all subclasses.
Calibration must come before gating: `apply_calibration` renormalizes before scaling to the LUT
voltage, which would undo an earlier ramp.

**Variants.** Assigning a vector to a user property expands it into variant combinations, governed
by `VariantCombinationMode` (Cartesian / PairwiseStrict / PairwiseScalarExpand) and
`VariantSelectionMode` (Serial / ShuffleUniform / ShuffleLeastUsed / CustomSelector). The
combination table is cached and invalidated by a signature hash — see
`refresh_variant_cache_if_needed_`.

**Time is seconds in the object, milliseconds in the GUI.** `Duration`, `WindowDuration`,
`ClickDuration`, `OnsetDelay` and `ISI` are stored in seconds and used that way by every signal
computation and by `toStruct`/`fromStruct`. GUIs display and accept milliseconds. The factor is
declared per property in `propMeta` as `'scale', 1000` and read back via
`stimgen.StimType.display_scale(pm)`; `displayValue = propertyValue * scale`. Consequences:

- `label`, `format` and `limits` in `propMeta` are all in *display* units. Every numeric property
  except `Fs`/`ApplyCalibration`/`ApplyWindow` renders as an expression text field that ignores
  `format` (even a `(1,1)` one), so the unit has to be in `label` -- `'Frequency (Hz)'`.
- `build_expression_context_` returns display units, so `evalPropertyExpression` both takes and
  returns milliseconds. Every caller divides by the scale before assigning to the property — that
  single division is the only conversion, so don't add another.
- Time axes (`plot`, `plot_spectrogram`, StimPlayer signal plot, CalibrationGui temporal response)
  are drawn in ms. The CalibrationGui transfer plot keeps click duration in µs, because that axis
  is shared with frequency in Hz.
- A property whose units depend on another property overrides its own `propMeta` entry — see
  `Tone.WindowMethod`, where `WindowDuration` is ms/percent/periods depending on the mode.
  Widgets already on screen were built from the old metadata, so the subclass also implements
  the `on_gui_changed` hook and calls `refresh_gui_widget(prop)` to retitle/rescale the affected
  field. Both generators feed that hook: `create_gui` via `interpret_gui`, `StimPlayer` via
  `set_gui_handles` + `notify_gui_changed`. The hook fires for GUI edits only, so programmatic
  assignment and `fromStruct` are unaffected by it.
- A varying *stored* unit converts in `effective_window_duration_` (called by the `Window`
  getter), never in `update_signal` — that runs repeatedly and an in-place conversion would
  compound on every call.
- A derived time property should be removed from `propMeta` rather than shown read-only (there is no
  read-only widget). `SoundFile` does `base = rmfield(base,'Duration')` because `Duration` is slaved
  to the selected file, and writes it from inside `update_signal` behind a guard flag that
  suppresses the `SetObservable` listener for that one write.

**GUIs are generated, not hand-built.** `create_gui` reads `propMeta()` and builds a label+widget
grid; widget type is inferred from the property's class unless overridden. Subclass `propMeta`
defines its own fields then calls
`stimgen.StimType.merge_prop_meta(m, propMeta@stimgen.StimType(obj))`. A subclass with clean
metadata appears in `StimPlayer` with no player-side changes.

`propMeta` may return a different *set* of rows depending on state (the `Background` group
lists only what its type uses). An edit that changes that set rebuilds the panel in both
generators — `interpret_gui` (delete the grid, `create_gui` into its container) and
`set_prop_` (`on_bank_selection_changed`) — last in the callback, since it deletes the widget
that fired it. `group_prop_meta` orders the sections `Waveform`, any custom groups (in the order
`propMeta` first names them — a `Patch` node's section is one), then `Level`, `Timing`,
`Background`, `Variant`. A misspelled canonical name therefore shows up as a section of its own.

Widget types are `numeric`, `text`, `checkbox`, `dropdown`, and `button`. A `button` entry is an
*action*, not a property: its field name is only a widget `Tag` (it need not name a real property),
and it declares `text` (caption) and `callback` (a public no-argument method on the stimulus
object) — see `SoundFile.BrowseFiles`. Every row is built by one method,
`StimType.build_prop_widget` (public, `Hidden`, because `StimPlayer` is not a subclass): label,
widget, tooltip, display scale, expression fields for vectorizable properties, and
`UserData.labelHandle`/`labelFormat`. A new widget type is added there only. The two generators —
`@StimType/create_gui.m` and `@StimPlayer/on_bank_selection_changed.m` — call it and keep only
their own layout and edit handling: each wires `ValueChangedFcn` itself (`interpret_gui` /
`set_prop_`), skipping a `uibutton`, which has no such callback, and each passes an action handler
that runs a button's method inside try/catch, reports a failure and rebuilds its panel on success.
`resolve_widget_type` and `localFormatPropertyValue_` are public `Hidden` statics for the same
reason; do not copy them into `StimPlayer` again.

**Tooltip text lives in one JSON file, never in the code.** `+stimgen/tooltips.json` holds every
hover string in the package, in one section per class; `stimgen.util.tooltip(source, key)` is the
only way to read it. Every `propMeta` entry declares its `tooltip` as
`stimgen.util.tooltip(obj, propName)` — one line of plain text applied to both the label and the
widget by both generators, and re-applied by `refresh_gui_widget` (so a property whose metadata
varies, like `Tone.WindowDuration`, swaps tooltip along with label; those cases get one key per
case, e.g. `WindowDuration_Proportional`). A new property needs an entry in the JSON and a lookup
in `propMeta`. Lookup walks the class section then each superclass section, so a subclass overrides
an inherited entry just by declaring the same key — that is how `ClickTrain.Duration` retitles the
base-class text without editing `@StimType/propMeta.m`. GUI code with no stimulus object passes a
section name instead (`stimgen.util.tooltip('StimPlayer','RunBtn')`); `@StimPlayer/create.m`,
`@StimInspector/build_ui_.m` and `+calibration/@CalibrationGui/` all do
this for their own controls and toolbars, as do `@SpotCheck/build_ui_.m` and
`+calibration/@FilterShaper/build_ui_.m`. An unknown key returns `''` and logs a warning rather
than erroring, so a missing tooltip never blocks a GUI. The file is cached and re-read on change,
so edits take effect without `clear functions`.

**Class discovery globs names, then checks the class.** `StimType.list()` takes the loose `*.m`
files in `+stimgen/` and its `@Class` folders, and keeps only what `meta.class` says is a concrete
subclass of `StimType` that is not declared `Hidden` — so a helper class such as `LogSink` or
`HardwareHost`, or a class folder such as `@StimPlayer`, is never offered as a stimulus, and
`@Patch` is. There is no name-based exclusion list. A new stimulus file or class folder is
automatically offered in GUI dropdowns. A `StimType` subclass that must *not* be offered as a
stimulus says so itself with `classdef (Hidden)` — there is no list to add it to — which is what
`stimgen.CapturedSignal` does. (The attribute is not inherited: `StimType` is itself `Hidden`.)
Self-excluding by construction beats a name someone has to remember to add.

**Flattening (`stimgen.Patch`).** A Patch exposes each component parameter as a *dynamic property*
named `<NodeLabel>_<ParamName>` (`Osc1_Frequency`), created and destroyed as the graph is edited.
Everything in this package addresses properties by name through `isprop` and dynamic field access,
all of which accept dynamic properties — so graph parameters are first-class stimulus parameters
for free: variants, `toStruct`/`fromStruct`, both GUI generators, expression fields, StimInspector.
Consequences if you touch this:

- The separator must stay `_`. A dot would be stripped by `rewrite_qualified_property_refs_`, and
  would not be a legal identifier or struct fieldname.
- `Patch.propMeta` must set `widget` explicitly on every entry. `resolve_widget_type` falls back to
  `metaclass(obj).PropertyList`, which never contains dynamic properties.
- `create_listeners` only walks `metaclass(obj).PropertyList`, so `Patch.rebuild_params_` attaches
  its own `PostSet` listener per dynamic property.
- `Graph` is first in `UserProperties`: every restore path assigns in that order, and the nodes
  must exist before their parameters can be written. Same reason as `SoundFile.Catalog`.
- `rebuild_params_` rewrites `UserProperties` on every topology change, so it re-appends
  `StimType.BackgroundProperties` itself; the constructor's one-time append would not survive.
- The constructor cannot hand a graph parameter to the `StimType` constructor, which screens
  names before the graph exists. It splits its arguments: declared properties (`Graph` among them)
  go to the base constructor, graph parameters are assigned afterwards. The default one-oscillator
  graph is installed only when the caller gave no `Graph`.
- A component declares no tooltip text. Each parameter's hover text is the `Patch` section's
  `<Kind>_<Param>` key in `tooltips.json` (`Oscillator_Frequency`), looked up by `Patch.propMeta`;
  the editor's inspector reads the same `propMeta` entry. A new component needs those keys.
- A component that draws anything its parameters do not determine (a `NoiseSource` with Seed 0,
  a `TORC` node's phases) overrides `render_info()`. `Patch.update_signal` captures it per node
  with the waveform, and `Patch.generation_record` returns it: read from the components at call
  time it would be missing on a `copy()`, whose components are fresh.
- In `"Tone"` calibration mode the anchor is taken from the audio path only: the output node
  and what is patched into `Mixer` inputs. A node routed into any other parameter is a
  modulator, whatever its frequency.
- Each node is its own panel section, a *custom group* (`"Osc1 (Oscillator)"`), which
  `group_prop_meta` places between `Waveform` and `Level`.
- `Patch.apply_calibration` follows `SoundFile`'s: `assert_filter_rate`, `filter_aligned`, then
  `compute_adjusted_voltage("filter", value, level)`, and `Engine.LutRmsPerVolt` when
  `LevelReference` is `"rms"`. The normalization rule is one private function,
  `@Patch/private/normalize_to_reference_.m`.

**Errors thrown inside a property listener become warnings.** `onPropertyChanged` regenerates the
signal, so anything `update_signal` raises is downgraded and never reaches the caller. Two places
account for this: `Patch.validate_graph_` rejects cycles at *assignment* time rather than at render,
and `StimPlayer`'s `set_prop_` captures the previous value and rolls it back when the regeneration
that follows an assignment fails.

**`Signal` is empty unless it is valid.** A generation that fails leaves no waveform:
`call_update_signal_with_variant_cycle_` and `apply_variant_index_and_update_` empty `Signal` in
their catch (and release the variant-cycle lock, which is taken *before* selection, so the
selection runs inside the try). `update_signal` assigns `Signal` before it normalizes, calibrates
and gates, so whatever a failure leaves behind is none of those. Assigning `Calibration` empties it
as well (`set.Calibration`): the property is deliberately not observable, because regenerating
selects the next variant, so the waveform is dropped rather than rebuilt. Every reader that plays
or measures regenerates on an empty `Signal` (`play_preview`, `capture_stim`, `update_signal_plot`,
`Playable.start`); do not add one that trusts a non-empty `Signal` it did not just generate, and
do not catch a generation error without leaving `Signal` empty. `StimPlayer.load_calibration_`
regenerates the bank itself, each item on its active combination (`set_variant_index`).

**The output range is `StimType.OutputRangeVolts`, judged on the waveform.** `apply_calibration`
(base, `SoundFile`, `Patch`) compares `max(abs(Signal))` with it, not the table voltage: that
voltage is a sine's peak, and an rms-normalized waveform peaks several times higher.
`StimPlayer.update_buffer` refuses a buffer beyond it (and an empty one) before writing, as
`play_via_hardware_` does for a preview.
**A vector property in `UserProperties` is a variant axis.** `get_variant_source_values_` scans
`UserProperties` and treats anything with `numel > 1` as a combination axis, so a property holding
bulk data — `CapturedSignal.Waveform`, a whole recording — must be left out of it or a million
samples become a million combinations. The cost is that such a property does not survive
`toStruct`/`fromStruct` or a `.spl` bank; `CapturedSignal` accepts that and is documented as a
session object rather than a persistence format. Overriding `is_non_vectorizable_property_`
instead does not work: that path *errors* on a non-scalar value rather than passing it through.

**A background never changes `Signal`, and is never played by stimgen's own Run.** `Signal`
stays the stimulus alone, so Run, the inspector, SpotCheck, capture and `level_request` read
what they always did; only Play, the signal plot and the hardware preview show the stimulus in
its background (`audition_signal`). `StimPlayer`'s hardware Run plays `Signal` and
`confirm_run_` says so when a bank item has a background. Rules that keep this honest:

- The `Background*` properties are declared on the base class and appended to every instance's
  `UserProperties` by the `StimType` constructor (`BackgroundProperties`; skipped when
  `supports_background_()` is false, as for `CapturedSignal`). `UserProperties` is the one list
  the variant system, serialization, the expression context and the parameter summary walk, so
  no second list exists. They are deliberately **not** in `CoreProperties`.
- A setting the current type does not use is *inactive* (`is_inactive_background_property_`)
  and skipped by `get_variant_source_values_` and `current_parameter_summary` — otherwise a
  `BackgroundLevel` vector left under `"None"` multiplies the combinations of a stimulus with
  no background. Those callers ask `is_inactive_property_`, the general form: a subclass whose
  `propMeta` hides a property in some mode overrides it, starting from the base call, and names
  the same property under the same condition (`Noise`: `SpectralSlope`, `IRNDelay`, `IRNGain`;
  `TORC`: the depth of the envelope scale not in use). Hidden in the panel and inactive as a
  variant axis are one rule; an inactive property is still serialized.
- Assigning a `Background*` property regenerates `Signal` like any other property. Do not
  special-case it away: the assignment can add or remove a variant axis, which resets the
  active index, and a `Signal` left from the old combination would then be misdescribed. The
  loop is never built inside `update_signal`, which is what keeps that cheap.
- Nothing is cached on the object. `background_source` memoizes loops by `Key`, recomputed
  from the settings (and a fingerprint of the calibration) on every call — a `copy()` carries
  none of its source's listeners, so a cache cleared by a listener would go stale there.
  `Key` equality is how a presenter knows two stimuli share a background; it is the active
  combination's, so a vector `SoundLevel` does not change it and a vector `BackgroundLevel`
  does.
- The noise loop is seeded through `Noise.RandomStream` (hidden, `NonCopyable`, not
  observable). The global stream is neither read nor reseeded.
- `BackgroundModulation`: the gate shapes the *deviation* (from gain 1 / zero frequency
  deviation), never the carrier — `deviation_gate_` runs ones through `apply_gate`; there is
  one level (`SoundLevel` is the carrier's, `background_level_` returns it, `BackgroundLevel`
  is removed from `propMeta` and always inactive); and the level is carrier-referenced, with
  no renormalization after the modulation. `level_offset_db()` is the resulting offset and
  `level_request` carries it as `expected_offset_db`, which `level_as_calibrated` subtracts.
  The `Constant`s are `"filter"`/`"rms"` for the family because a constant cannot follow the
  `Background` property. An error in `update_signal` empties `Signal` before rethrowing, for
  the reason `apply_calibration`'s rate check does.

**Reading a variant value without advancing it.** `selected_value` reselects when called outside a
variant cycle — it advances the selection order and bumps the use count, because generating the
next stimulus is what it is for. Code that only wants to *report* what the last generated waveform
was made from must use `StimType.active_variant_values`, which returns the active combination and
touches no selection state. Asking with `selected_value` changes the answer. The `Time` and `N`
getters follow this rule through `active_duration_` (locked combination inside a cycle,
`active_variant_values` outside), so a plot refresh reading `Time` does not step the variant.
`Time` is `(0:N-1)/Fs`.

**What a waveform was generated from is `generation_record`.** `StimType.generation_record()`
describes the waveform in `Signal` — class, rate, length, the active combination and its variant
values, measured rms and peak — through the same non-advancing readers. It reports variant values
only, never every property: a `SoundFile` catalog can embed audio. A subclass whose waveform
depends on more than its property values overrides it, starting from the base call, and adds what
reconstruction needs.

**`DMR` waveforms are a contract with data already recorded.** `stimgen.DMR` (dynamic moving
ripple / ripple noise, Escabí & Schreiner 2002) is a pure function of its properties, `Fs` and
`DMR.GeneratorVersion`: the same seed must give the same segment for as long as that version
stands. Everything that fixes the waveform is in `plan_from_`, `trajectories_`, `envelope_db_`,
`kernel_`, `map_`, `erf_divisor_`, `trajectory_divisor_` and `render_` — the generator (`mrg32k3a`,
`NormalTransform` `Inversion`), the
substream map (1 carrier phases; 10l+1 and 10l+2 envelope l's ripple-density and modulation-rate
knots), the knot grid, the cubic-convolution interpolant, the erf mapping, the 32-point
Gauss–Legendre phase rule, the carrier grid, the amplitude expression, the ripple-noise combination
and the summation order. Changing any of them bumps `GeneratorVersion` and the golden values in
`tests/DMRTest.m`. Paper-derived defaults live in one bannered properties block; the places the
class reads or departs from the paper as printed are listed in the class help and in
`documentation/stimgen_StimTypes.md#dmr`, and named in every record's `Rules`. `Seed` is a
non-negative integer with no "reseed randomly" value. The `"Uniform"` erf scaling divides by the
standard deviation of *what erf is applied to*: `M/√8` for the ripple-noise sum and
`√(DMR.KnotInterpolantVariance)` = √(57/70) for a knot sequence — erf comes after the
interpolation, which lowers the variance of unit-variance knots. Dividing the knot sequence by √2
alone (version 1) left Ω and Fm weighted toward mid-range instead of flat, which is what the paper
states and what its Fig. 2A,B show; `tests/DMRPaperTest.m` holds the paper's stated statistics
(flat parameters, the Eq. 9 correlation and its 3 ms by quarter-octave peak, the ripple-noise
variances, per-carrier level + 10·log10(230)) and fails for a scaling that is not flat. Ω(t), Fm(t) and Φ(t) are functions of t
alone, so `envelope_at` returns the envelope synthesis used at any sampling; do not add a second
evaluation path. `envelope_from_record` and `trajectory_from_record` (static, a record alone, no
synthesis) are not one: they rebuild a plan from the record (`plan_from_record_`) and go through
`envelope_of_` / `trajectory_of_`, the same helpers `envelope_at` and `ripple_trajectory` call.
`stimgen.TORC` likewise captures its ripple list in `update_signal` for its `generation_record`,
and `TORC.envelope_from_record` evaluates it through `ripple_envelope_`, as `dynamic_spectrum`
does. Analyses (ephys_analysis's STRF panel) read presentation logs through these. The DMR half
of `generation_record` is captured inside `update_signal`, never rebuilt at call time.

**A presenter selects variants through the stimulus, never by index.** `update_signal()` called
outside a variant cycle is the one call that selects the next combination per
`VariantSelectionMode` and regenerates it; `set_variant_index`/`step_variant` pin an index and
bypass the mode (right for previews and stepping, wrong for a run). `StimPlayer`'s Run calls
`reset_variant_selection()` then `update_signal()` on every stimulus at start, `update_signal()`
on the presented one after each trial, and logs the index played in `StimVariant`. `Reps` is per
bank item, shared among its combinations, and never rounded: an uneven split is shown and warned
about, not corrected.

**The dB SPL scale is defined in exactly one place.** `Engine.volts_to_spl` (static) and the
`spl_from_volts` instance wrapper are the only conversion from measured volts to a level:
`20*log10((v/MicSensitivity)/Engine.ReferencePressurePa)`. `compute_spl_voltage_`,
`analyze_background_`, `LiveMonitor.convert_spectrum_`, `stimgen.util.sound_levels`,
`stimgen.util.level_as_calibrated` and `StimInspector.to_db_` (every level the inspector draws)
all route through it. Do not write the
expression again anywhere — it used to exist as eight copies, one of which added the calibrator's
`ReferenceLevel` on top of the 20 µPa reference and so counted the calibrator twice (harmless at
the default 94 dB, 20 dB wrong at 114). `ReferenceLevel` is a property of the *calibrator* and is
read only by `calibrate_reference`, which uses `spl_to_pressure` to turn it into V/Pa. `.esgc`
schema version 2 marks the fix; `Engine.load` warns on a version 1 file whose `ReferenceLevel`
is not 94.

**A LUT voltage is anchored to the table's own `normative_db`, not the live `NormativeValue`.**
Every `tone`/`click`/`swept_sine` table records the `NormativeValue` it was solved for when the
sweep committed it, and `compute_adjusted_voltage` scales from that via
`Engine.lut_normative_db(table, fallback)`. `NormativeValue` is a setting for the *next* sweep
(the GUI pushes its field into the engine before every action), so scaling from it shifted every
drive by however far the field had moved. `.esgc` schema version 3 marks the field; `Engine.restore`
stamps older files' tables with the `NormativeValue` saved beside them. Anything that reads a stored
voltage must go through the table's value too.

**A LUT voltage is the peak of a sine.** `calibrate_tones` plays `ExcitationVoltage` times a
unit-amplitude tone and solves for the drive that gives `normative_db`, so a tone/swept-sine table
voltage `V` is a sine's peak and that sine's rms is `V/sqrt(2)`. A peak-normalized (`absmax`)
stimulus is scaled to `V`; an rms-normalized one (`Noise`, `AMnoise`, `AttackModNoise`, `TORC`,
`DMR`, `SoundFile` or `Patch` with `LevelReference = "rms"`) is scaled to `V * Engine.LutRmsPerVolt`, the same rms.
`apply_calibration`, `SoundFile.apply_calibration`, `Patch.apply_calibration` and `filter_level_reference` read that constant;
do not restate it. Scaling an rms-normalized waveform to `V` itself played it 3.01 dB high, which is
what `tests/LevelConventionTest.m` pins down (offline on a flat table, and through the simulated rig
the way SpotCheck measures).

**A sweep holds one excitation voltage, and a click's SNR is not a spectral figure.**
`calibrate_tones`, `calibrate_clicks` and `calibrate_swept_sine` read `ExcitationVoltage` once and
pass it to `compute_spl_voltage_`, because the engine pumps the event queue between measurements
and a setting changed mid-run used to be applied to points already played; the CalibrationGui
setting callbacks ask `settings_locked_()` first and refuse while `Busy_`. For a click,
`estimate_noise_snr_` with no tone frequency measures how peaked the spectrum is, so the click
sweep and `test_clicks` use `click_snr_` (response peak over the peak the pre-click noise would
reach). Mic Sensitivity is not a remembered GUI preference: `set_configuration` marks any value it
is handed as known.

**A sweep refuses what it cannot measure.** `check_sweep_start_` (all three sweeps) raises when
`ExcitationVoltage` is above the output ceiling and logs once when the sensitivity is the
placeholder; `calibrate_tones` drops a frequency at or above Fs/2; `calibrate_clicks` raises
`noClickResponse` when the record's peak does not stand 6 dB over its noise's (`RecordDuration`
lengthens the record). The ceiling is `Engine.output_ceiling()` (public; `MaxOutputVoltage`
lowered to the adapter's `full_scale()`), and the LiveMonitor's committed-table views draw it,
not `MaxOutputVoltage`. Each table carries `mic_sensitivity`, `mic_sensitivity_known` and
`measured_on`; nothing rescales a table when the reference is measured again
(`calibrate_reference` logs the difference, and `Batch` refuses to complete on it).
`aggregate_headroom_` is the worst case, not the mean. `refine_lut_` does not correct from a
point whose test recording clipped, does not take a point past the ceiling, and keeps the
best-tested table when it does not converge. `design_filter` removes `filterTest` and records
what the taps realize (`realizedCorrectionDb`, `fitErrorDb`) beside the specification.

**A frequency the rate cannot hold is an error.** A class that synthesizes from a frequency calls
`assert_below_nyquist_(freqHz, what)` in `update_signal` (`Tone`, `FMtone`, `SweptSine`,
`ContinuousTone`); it empties `Signal` and raises `stimgen:StimType:FrequencyAboveNyquist`. Code
that configures such an object property by property holds updates while it does (the engine's
sweeps do), or a default above Nyquist at a low rate fails under the listener on the way.

**A broadband level is taken about the mean.** `level_as_calibrated`'s rms, a capture's
`noise.rms_v` and `capture_snr_db` remove the mean, as `sound_levels` and `measure_background`
do; the offset itself is `capture.dc_offset_v`. A peak is taken as recorded, because the click
table is. `capture_snr_db(capture, mode)` compares peaks for a `"peak"` level. For an rms level
`level_request` also carries the energy a `cos2` gate removes as `expected_offset_db`.

**A click is a whole number of samples.** The click table is keyed on `round(fs*dur)/fs`, and
`apply_calibration` looks a `ClickDuration` up the same way. **A char value is one value:**
`get_variant_source_values_` and `get_selected_property_value_` never treat a char row as a
vector of variants.

**A level measured at the peak is labelled dB peSPL.** The click table (and anything
`level_request` measures in `"peak"` mode — a click, a `SoundFile` with `LevelReference = "peak"`)
is built from `max(abs(y))/sqrt(2)`: peak-equivalent SPL, baseline-to-peak. It is not comparable
to an rms dB SPL, so every axis, caption, table row and status line showing such a level takes its
unit from `stimgen.util.level_unit(mode)` (`'dB peSPL'` / `'dB SPL'`) rather than hard-coding
`"dB SPL"`. `level_as_calibrated` returns it as `level_unit`; LiveMonitor's click panel uses
`panel_level_unit_`; `ClickTrain` retitles its Sound Level field. A new display of a click level
goes through the same helper.

**Frequency weighting is not a bilinear IIR.** `stimgen.util.weighting_db` is the curve (for
spectra and band levels); `stimgen.util.sound_levels` applies the IEC 61672-1 A/C networks to
a *waveform* by evaluating the analog transfer function on the record's zero-padded FFT grid,
which is exact in magnitude and phase up to Nyquist at any rate. The obvious alternative, a
bilinear-transformed IIR, compresses the top octave — its A curve is 7 dB low at 16 kHz on a
48 kHz converter. Band arithmetic (IEC 61260 base-ten centres) is `stimgen.util.band_levels`,
shared by `analyze_background_` and the inspector's Bands tab.

**Continuous classes invert three base-class assumptions.** For anything mixing
`stimgen.continuous.Playable` (`ContinuousTone`, `ContinuousNoise`):

- `Duration` is the *loop-block length*, not the stimulus length. It sets frequency resolution:
  `ContinuousTone` snaps `Frequency` to integer cycles per block (reported by `RealizedFrequency`),
  and `ContinuousNoise` bins are spaced `Fs/N`, so a narrow band needs a long block.
- **Never call `apply_gate`.** A ramp inside a looping block fires once per lap. `ApplyWindow`
  defaults to false, the window properties are stripped from `propMeta`, and `update_signal` does
  not gate whatever `ApplyWindow` says; the fade lives on the stream as `RampDuration`.
- `update_signal` must end with `refresh_stream_()`, which crossfades a running stream to the new
  block.

A host class also: passes its defaults (`Fs` 48000, `Duration` 1) and a `UserProperties` list ending
in `Playable.ContinuousProperties` *ahead of* `varargin` to its superclass constructor (a Constant,
because the list is built before the object exists); routes `propMeta` through
`continuous_prop_meta_`, after removing the inherited rows it does not use (`Tone`'s `Polarity`,
`Noise`'s filter-design properties); returns false from `supports_background_`, since it is itself
the ongoing sound; and overrides `copyElement` to call `detach_stream_`, or a copy would share the
live audio device. The panel's Start/Stop and Edit Source rows are ordinary `button` entries
(`callback` `'toggle'` / `'edit_envelope_source'`, public no-argument methods); Start/Stop's `text`
is computed from `IsRunning`, and `start()`/`stop()` call `refresh_gui_widget('StreamControl')`,
which re-captions a button from its metadata.

`ContinuousNoise` synthesizes in the frequency domain rather than reusing `Noise`'s `randn`+FIR,
which is not loop-safe. It also sets the protected `suppressCalFilter_` flag (the one seam added to
`@StimType/apply_calibration.m`; `stimgen.AM` sets it too, having no spectrum to equalize) and folds
the calibration filter in as a magnitude response, because time-domain filtering would reintroduce
the transient. That path runs `assert_filter_rate` itself, since the base check is skipped with the
filter.

**Three ways to an ongoing sound, and they do not share code.** `stimgen.continuous` is the
sound-card path, driven by the stimulus object (`start()`/`stop()`, live crossfade, an envelope from
another stimulus). `stimgen.stream` (`StreamEngine`, `StreamingOutput`, the block generators opened
by `open_block_generator`) feeds an output ahead of time for multi-hour hardware playback, and has
no sound-card output class. The `Background*` properties describe a sound a *presenter* plays under
its stimuli. A `Continuous*` object is not streamable (`open_block_generator` refuses anything that
is not exactly `Tone` or `Noise`) and has no background. New continuous-hardware work belongs in
`stimgen.stream`, not here.

**StimPlayer treats a continuous bank item as not a trial.** `StimPlayer.is_continuous` is the one
test. A Run never selects such an item (`select_next_idx`), does not count its repetitions
(`total_count_`), and never writes it to a hardware buffer (`update_buffer`); Play toggles its
stream instead of auditioning it (`play_preview`), and `sync_play_button_` captions the Play button
for the *selected* item.

**The kind of noise is `Noise.spectral_gain`.** `stimgen.Noise` has `Spectrum` (white/pink/brown/
blue/violet/custom + `SpectralSlope`; `"ltass"`, a *simplified* speech spectrum that must stay
labelled an approximation; `"table"` + `SpectrumTable`, a scalar struct because a multi-element
numeric property would be a variant axis), `Distribution` (gaussian/uniform) and IRN
(`IRNIterations`/`IRNDelay`/`IRNGain`), listed once in `Noise.SpectrumProperties` and appended to
the `UserProperties` of every class built on it. The colour and the IRN network are one complex
gain, `Noise.spectral_gain(f, shape, band)`, applied before the band-pass by `shape_noise` (FFT)
in `Noise` and per bin in `ContinuousNoise`; do not write the slope or the comb a second time.
The default (white, gaussian, 0 iterations) takes none of that path and is draw-for-draw the
noise the class made before, which seeded backgrounds and the stream depend on --
`has_default_spectrum()` is that test, and `stimgen.stream.NoiseGenerator` refuses anything else.
An IRN network's start-up (iterations x delay) is generated and dropped like the band filter's.
The shaping is before calibration, so with an equalizer the stated spectrum is at the microphone.

**One AM envelope.** `stimgen.AM.envelope` is the sinusoidal modulator; `stimgen.AM` is that
envelope with no carrier and `AMnoise` multiplies its noise by it. `AMnoise` has no `EnvelopeOnly`
any more (`AttackModNoise` keeps its own); a bank that saved one loads with the value ignored.

**The mixin is not in `StimType`'s hierarchy.** `stimgen.continuous.Playable` derives from `handle`
only, so it cannot touch anything `protected` in `StimType` — not `GUIHandles`, not
`merge_prop_meta`. Both were access errors during development. Reach protected state through the host
class, a public method (`refresh_gui_widget`), or duplicate the helper locally; the file has a local
`merge_` for exactly this reason.

**`Stream` is not reentrant.** `audioDeviceWriter` blocks when its queue is full, and blocking lets
MATLAB's event queue dispatch the timer callback on top of an in-progress frame write. That corrupts
the read pointers or releases the device mid-`step`, which crashes MATLAB with an access violation.
Keep the `inFrame_` guard, and keep `halt_()`/`stop()` retiring the timer *before* the device.
`start()` and `stop()` end in `halt_()` when the device fails under them, so `IsRunning` is never
left true with no timer. `set_envelope` on a running stream crossfades the envelope *gain*
(`envelope_gain_` is the one definition, read for the envelope being left as well), and an
envelope source is built with `ApplyWindow` off: its gate would loop with it.
Nothing in `tests/` opens the audio device: a test that called `start()` would play through the
speakers of whoever ran it.

**One output filter view.** `StimType.OutputFilter` (`"equalizer"` | `"shaped"`, non-vectorizable,
in `CoreProperties`) picks which of the calibration's two FIRs a stimulus plays through, and
`stimgen.util.output_filter_view(calData, which)` is the only place that choice is resolved: it
returns the calibration data with the chosen filter in the equalizer's fields (`filter`,
`filterGrpDelay`, `filterDesign.sampleRate`). All six readers of the equalizer call it first and
then read those fields as before: `@StimType/apply_calibration.m`, `SoundFile`, `@Patch/apply_calibration.m`,
`ContinuousNoise`, `stimgen.util.background_source` (via `background_spec_`'s `OutputFilter`, which
is also in the background `Key`) and `stimgen.stream.NoiseGenerator`. A new reader does the same;
do not read `CalibrationData.shapedFilter` directly in a stimulus. The level rule is unchanged
(filter, renormalize, table voltage), `"shaped"` with no shaped filter raises
`stimgen:util:noShapedFilter` and empties `Signal` rather than falling back, and the panel row
appears only where `uses_output_filter_()` says it changes the waveform.

**Calibration coupling.** A subclass's `CalibrationType` constant (`"tone"`, `"click"`,
`"filter"`, `"swept_sine"`) selects which LUT `apply_calibration` interpolates and which property
supplies the lookup key (Frequency, ClickDuration, or geometric mean of Start/StopFrequency). A new
calibration mode therefore requires coordinated edits in `Engine`, `apply_calibration`, and the
subclass constant.

**StimPlayer enables controls in two layers.** `lock_bank_controls_` holds a fixed list off during
a session; `sync_control_enable_` then keeps a control off while its precondition is missing (no
host, no route, no selection, empty bank) and runs at the end of every lock change. A new
bank-editing control goes in the lock list *and*, if it needs something, in a rule there; keyboard
shortcuts (`on_keypress_` in `create.m`) check the control's `Enable` rather than re-deriving it.
Every bank edit calls `mark_bank_dirty_`, or close/Load Bank will not offer to save it.

**The presentation log is saved, not just held.** A Run logs one row per presentation in
`StimOrder`/`StimOrderTime`/`StimPolarity`/`StimVariant`/`StimLateness` and, after the trigger and
before `advance_variant_`, the presented stimulus's `generation_record()` in `StimRecord` (in its
own try: a record that cannot be made never stops a session). `timer_startfcn` snapshots the run's
settings and bank into `RunInfo`, because the bank is unlocked and `HardwareRun_` cleared when the
timer stops. A hardware run is written by `autosave_presentation_log_` as the timer stops, to
`PresentationLogDir`; `save_presentation_log` writes any log on request. Both write
`presentation_log_struct_`, the one layout of a log file, as `bank_struct_` is the one layout of a
bank (`save_bank` and the snapshot). Anything new a trial should be traceable by goes in a
stimulus's `generation_record`, not in a new column. A row is taken back out when its trigger
write throws, and `timeSinceStart` is `toc` of a `tic` taken with `firstTrigTime`: do not time a
run on `now`. The bank runs at one rate: `open_stim` applies it and `update_buffer` refuses an
item at another (`RunRateMismatch`).

**Error identifiers** follow `stimgen:Class:Reason`. `StimPlayer.format_gui_error_message_` maps
known identifiers to user-facing guidance — a new user-triggerable error should get a case there.

**Serialization.** `toStruct`/`fromStruct` persist only the properties listed in the instance's
`UserProperties` string array, plus the core base-class set `StimType.CoreProperties` (one
constant read by both). A subclass property missing from `UserProperties` will not survive a
save/load round-trip. `StimType.fromStruct` is the only stimulus restore path — `load_bank`,
`duplicate_stim` (which passes the source's calibration as the optional second argument) and
`SpotCheck` all call it. Calibration likewise has one field list, `Engine.to_struct`, written by
`Engine.save` and `StimCalibration.toStruct`/`saveobj`, and one reader, `Engine.restore`, used by
`Engine.load` and `StimCalibration.loadobj`.

**Restoring generates once, when the stimulus is whole.** `StimType.fromStruct` holds regeneration
(`hold_updates(true)`) while it assigns, restores the serialized calibration, assigns
`ApplyCalibration` **last**, releases, and then calls `update_signal()` once in a try/catch. Assigned
live, every restored property synthesized the waveform again — against a partly restored stimulus,
advancing the variant selection each time, and against the default, empty `StimCalibration`, which
logged a critical `No calibration data available for stim` about a stimulus that was calibrated.
The explicit call is required: with the listeners held nothing else generates, and the closing
`ApplyCalibration` assignment is not even an event when the saved value is false (`AbortSet`). A
stimulus that cannot be generated is still returned, with one critical log line. Route any new
restore through `fromStruct` rather than writing another.

**Assigning many properties: hold, assign, release, generate.** `StimType.hold_updates(tf)` (public,
`Hidden`; returns the state it found) makes `onPropertyChanged` return without regenerating.
Releasing does not regenerate — the caller calls `update_signal()` itself. `fromStruct`,
`StimPlayer.apply_remembered_settings_` and both panel edit handlers (`interpret_gui`,
`set_prop_`) are the users: a panel edit is one assignment and one generation, not the
listener's plus the handler's. A variant-policy edit still invalidates the
combination cache while held, and property validation still runs.

**Logging.** `stimgen.util.vprintf(level, [red], msg, ...)`, gated by the global `GVerbosity`
(-1 log-only, 0 critical, 1 info, 2 debug, 3 verbose, 4 trace). With values `msg` is a printf
format string; with none it is literal text, so `ME.message` and Windows paths survive. It
accepts an `MException` directly. Nothing in the path throws — stimgen logs from inside catch
blocks.

By default it prints to the command window and appends to a daily log under
`fullfile(tempdir,'stimgen_error_logs')`. A host that has its own logger installs a
`stimgen.LogSink` (`stimgen.util.logSink(sink)`), after which every message is forwarded and
**stimgen writes nothing of its own** — one log per session instead of two. This is the third
abstract seam, alongside `HardwareHost` and `HwAdapter`, and the same rule applies: new `LogSink`
methods must be concrete with a safe default (`isEnabled` already is), or every host's subclass
becomes unconstructable. See `documentation/stimgen_logging.md`.

## File formats

- `.esgc` — calibration data (`Engine.save`/`Engine.load`). Legacy `.sgc` is not supported.
- `.spl` — stimulus banks (`StimPlayer.save_bank`/`load_bank`).
- `.spatch` — a single `stimgen.Patch` (`PatchEditor`'s File menu; `save_patch_`/`load_patch_`).
- `.eprot` — host protocol files; loaded only through `HardwareHost.loadProtocol`.
- `+stimgen/tooltips.json` — the tooltip catalog, read only through `stimgen.util.tooltip`. Ships
  with the package; a copy of `+stimgen/` without it loses all hover help.

## Hardware parameter contract

`StimPlayer` resolves these names from the host at Run time: `BufferData_0/1`, `BufferSize_0/1`,
`x_Trigger_0/1`. If any are missing (or no protocol is loaded/connected) Run asks before starting a
dry run that plays nothing, naming what is missing (the same `confirm_run_` dialog lists uneven
`Reps`, a bank item longer than the shortest ISI — ISI is onset to onset — and items with a
`Background`); a run that started with them and loses one
stops with `stimgen:StimPlayer:HardwareLost` rather than continuing silently. Preview falls back
to the host's calibration adapter. These match the `StimGenCircuit.rcx` RPvds circuit template that a host
application's hardware circuit must expose to support hardware-triggered playback.

## Documentation

`documentation/` holds per-class guides; `stimgen_overview.md` is the entry point. Keep them in
sync when changing public behavior. A new stimulus class needs a row in the summary table and a
section in `stimgen_StimTypes.md`; a new component needs a row in the component table in
`stimgen_Patch.md`.
