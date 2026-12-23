# stimgen.StimType

`stimgen.StimType` is the abstract base class for editable stimulus objects in the `stimgen` package. This is a developer reference for subclassing and integration; for tool usage start at [stimgen_overview.md](stimgen_overview.md).

Source class:

- [+stimgen/@StimType/StimType.m](../../+stimgen/@StimType/StimType.m)

Concrete subclasses: `Tone`, `Noise`, `AM`, `AMnoise`, `AttackModNoise`, `FMtone`, `ClickTrain`, `SweptSine`, `TORC`, `DMR`, `SoundFile`, `ContinuousTone`, `ContinuousNoise`, and the background modulations `BackgroundAM`, `BackgroundGap`, `BackgroundFM` (loose `.m` files in `+stimgen/`; see [stimgen_StimTypes.md](stimgen_StimTypes.md) and [stimgen_SoundFile.md](stimgen_SoundFile.md)). Subclasses define the constants `CalibrationType` and `Normalization`.

The two `Continuous*` classes also mix in `stimgen.continuous.Playable`, which reinterprets `Duration` as a loop-block length and adds self-driven gapless playback — see [stimgen_continuous.md](stimgen_continuous.md).

## What The Base Class Provides

- shared stimulus properties (`SoundLevel`, `Duration`, `Fs`, windowing controls)
- waveform storage (`Signal`)
- calibration integration (`ApplyCalibration`, `Calibration`, and `OutputFilter`: the flat equalizer or the fitted shaped filter — see [stimgen_FilterShaper.md](stimgen_FilterShaper.md#playing-a-stimulus-through-it))
- plotting and preview playback helpers
- serialization helpers (`toStruct`, `fromStruct`)
- GUI-generation and property metadata hooks
- the ongoing background a stimulus is embedded in (`Background`, `BackgroundLevel`, ...) and the methods a presenter reads it through (`get_background`, `get_embedding`, `embedded_signal`) — see [stimgen_Background.md](stimgen_Background.md)

Subclasses implement `update_signal` and set class constants for calibration and normalization behavior.

## Construction

Every subclass constructor takes `Name,Value` pairs and assigns them to public properties:

```matlab
t = stimgen.Tone('Fs', 48000, 'Frequency', 4000, 'Duration', 0.05);
n = stimgen.Noise('HighPass', 500, 'LowPass', 16000, 'Calibration', cal);
```

Rules the base constructor enforces, all of them fail-fast:

- Arguments come in pairs. An odd count raises `stimgen:StimType:badConstructorArgs`, so `stimgen.Tone('Fs')` cannot quietly do nothing.
- Names are matched **exactly**. `'fs'` does not find `Fs`.
- Only publicly settable properties can be assigned. Unknown names, protected properties (`Signal`), and constants (`CalibrationType`) all raise `stimgen:StimType:unknownProperty`.
- There is no positional form. `stimgen.FMtone(48000, cal)` raises rather than being ignored.

Values are assigned before listeners are attached, so construction does not regenerate the waveform once per argument. Call `update_signal` when you want the signal.

### Subclass defaults must be prepended, not assigned afterwards

A subclass that wants its own defaults passes them to the superclass constructor **ahead of** `varargin`, so a caller's value is applied last and wins:

```matlab
function obj = ClickTrain(varargin)
    obj = obj@stimgen.StimType( ...
        'DisplayName', 'Click Train', ...
        'UserProperties', [...], ...
        'Duration', 1, ...
        'ApplyWindow', false, ...
        varargin{:});
end
```

Assigning those defaults *after* the superclass call — the older pattern — silently overwrites whatever the caller asked for. That is a quiet failure with no error to follow, so it is worth checking whenever a new subclass is added.

## Signal Update Lifecycle

The base class listens to observable property changes and recomputes waveform data.

Typical subclass update flow:

1. generate raw signal in `update_signal`
2. normalize (`apply_normalization`)
3. apply calibration (`apply_calibration`)
4. apply gating/windowing (`apply_gate`)

`Signal` holds a waveform only when all four steps succeeded for the settings and the
calibration the object has now. A generation that fails part-way empties it (it is assigned
before it is normalized, calibrated and gated, and what is left is none of those), and so
does assigning `Calibration`, which is not an observable property and regenerates nothing.
Code that plays or measures a stimulus regenerates when `Signal` is empty, so it meets the
error, or the new calibration, rather than a stale waveform: after `t.Calibration = cal`,
call `t.update_signal()` (or let `plot`, `play` or the player do it).

All concrete subclasses follow this order. Calibration must precede gating: `apply_calibration` renormalizes the waveform before scaling it to the voltage returned by the calibration lookup, so any onset/offset ramp applied earlier would be undone.

The voltage a tone/swept-sine lookup returns is the peak of a sine at the requested level. A peak-normalized (`"absmax"`) waveform is scaled to it as it stands; an rms-normalized (`"rms"`) waveform is scaled to that sine's rms, `Engine.LutRmsPerVolt` (1/√2) times the voltage, so both play at the same rms dB SPL for the same `SoundLevel`. Uncalibrated waveforms (`ApplyCalibration` false) keep `apply_normalization`'s nominal scale: unit peak or unit rms. See [What a LUT voltage means](stimgen_calibration.md#what-a-lut-voltage-means).

For a `CalibrationType` of `"filter"`, `apply_calibration` first checks that the equalizer was designed for this stimulus's `Fs`. A mismatch raises `stimgen:util:filterRateMismatch` and clears `Signal`, because the taps would otherwise correct the wrong frequencies with nothing in the output to show for it — see [Rate Checking](stimgen_calibration.md#rate-checking).

`refresh_plot_if_valid` keeps open plot handles synchronized.

Code that assigns many properties in a row suspends that per-assignment regeneration with
`hold_updates` (public, hidden) and generates once itself:

```matlab
was = obj.hold_updates(true);    % returns the state it found
obj.Duration   = 0.5;
obj.SoundLevel = 70;
obj.hold_updates(was);           % releasing does not regenerate
obj.update_signal();
```

`StimType.fromStruct` restores this way, so a loaded stimulus is synthesized once rather than once
per property, and starts on the first combination its selection mode picks.

`Time` is `(0:N-1)/Fs` -- exact 1/`Fs` spacing from 0 -- with
`N = round(Fs*Duration)` (at least one sample for `Time`). Both read `Duration`
through `active_duration_`: inside `update_signal` that is the combination being
generated; outside a cycle it is the active combination read with
`active_variant_values`, so reading `Time` or `N` (for example from a plot
refresh) never advances the variant selection.

## Variant Selection

Vectorized user properties (for example a `Tone` with `Frequency = [1000 2000 4000]`) define a set of stimulus *variants*. The class has explicit variant-control properties and cache management:

- `VariantSelectionMode`
- `VariantCombinationMode`
- `VariantSelectorClass`
- `VariantSelectorConfig`
- `VariantReselectOnUpdate`

`VariantReselectOnUpdate` does not decide whether `update_signal()` selects: generating a waveform always selects the next combination per `VariantSelectionMode`. The flag governs *reading*: with it on (the default), `selected_value()` called outside an update also selects, and with it off such a read returns the active combination's value. To hold one combination, pin it with `set_variant_index` (or `<` / `>` in a panel); code that only reports should read `active_variant_values`.

Supporting methods include:

- `build_variant_combinations_`
- `refresh_variant_cache_if_needed_`
- `select_variant_index_`
- `begin_variant_cycle_` / `end_variant_cycle_`
- `apply_variant_index_and_update_`
- `set_variant_index` / `step_variant`
- `get_variant_info`

This enables deterministic, shuffled, and custom selector-driven traversal of vectorized property combinations.

## Generation Record

`rec = obj.generation_record()` describes the waveform currently in `Signal`: what a
presenter logs next to a presentation so the stimulus a trial played can be identified
afterwards. It selects nothing and regenerates nothing — the variant state comes from
`get_variant_info` and `active_variant_values`, and the level figures are measured from the
samples on hand.

| Field | Meaning |
|---|---|
| `RecordVersion` | Layout version of the base fields (1) |
| `Class`, `DisplayName` | Class name with package; the stimulus's display name |
| `Fs`, `N` | Sample rate (Hz) and number of samples in `Signal` |
| `VariantIndex`, `NumCombinations` | Active combination (1-based) and how many there are |
| `VariantProperties`, `VariantValues` | The vectorized property names, and a struct of the values the active combination took |
| `CalibrationType`, `Normalization` | The class constants |
| `ApplyCalibration`, `ApplyWindow` | Whether calibration and the gate were requested |
| `OutputFilter` | `"equalizer"` or `"shaped"`: which calibration filter the waveform was played through |
| `SignalRms`, `SignalPeak` | Measured from `Signal` as it stands (`NaN` when empty) |

Only the vectorized properties are reported. A scalar property is the same for every
presentation and is already in `toStruct`; copying every property would put bulk data (a
`SoundFile` catalog can embed audio) into every trial.

A subclass whose waveform depends on more than its property values overrides the method,
starting from `generation_record@stimgen.StimType(obj)`, and adds what reconstruction needs.

## Expression Evaluation

Stimulus property expressions are evaluated through guarded helper methods:

- `evalPropertyExpression`
- `evaluate_property_expression_`
- `build_expression_context_`
- `rewrite_qualified_property_refs_`

These are used by editing workflows that support computed property values.

## GUI Integration

`create_gui` builds widget controls from metadata (`propMeta`) and property definitions.
Each label+widget row comes from `build_prop_widget(parent, propName, pm, labelFormat, actionFcn)`,
a public `Hidden` method that `StimPlayer`'s bank editor calls too, so both panels render a
property identically; each caller only places the row and wires its own edit handling.

Recent UI sync behavior includes `update_handle_value`, which keeps control state aligned after property updates and variant changes.

### Hover help

A `propMeta` entry may declare `tooltip`, a single line of plain text applied to
both the property's label and its widget. The text itself is never written in
the class — it is looked up in the one tooltip catalog, `+stimgen/tooltips.json`:

```matlab
m.Frequency = struct('label','Frequency','format','%.1f Hz','limits',[100 40000], ...
                     'tooltip', stimgen.util.tooltip(obj, 'Frequency'));
```

```json
"Tone": {
  "Frequency": "Tone frequency in Hz. Also the key used to look up the calibrated level. ..."
}
```

`stimgen.util.tooltip(source, key)` searches the section named after the
object's class, then each superclass section in turn, so `Tone.Frequency` comes
from the `Tone` section and `Tone.Duration` from `StimType`. A subclass
overrides an inherited entry by declaring the same key: `ClickTrain` retitles
`Duration` as the length of the click train that way, without touching the
`propMeta` call in the base class. GUI code with no stimulus object passes a
section name instead — `stimgen.util.tooltip('StimPlayer','RunBtn')` — which is
how the player, the inspector and the calibration GUIs get the hover text for
their own controls. An unknown key returns `''` and logs a warning through
`stimgen.util.vprintf`, so a missing tooltip is noticed but never stops a GUI
from building. The catalog is cached and re-read whenever the file changes, so
editing `tooltips.json` takes effect without clearing anything.

Both builders apply the text — `create_gui` and
`stimgen.StimPlayer.on_bank_selection_changed` — so a subclass declares the
lookup once and it shows up in the standalone panel and the bank editor alike.
`refresh_gui_widget` re-applies it along with the label, which matters for a
property whose metadata varies: `Tone.WindowDuration` swaps in a different
tooltip under each `WindowMethod`, using one catalog key per case
(`WindowDuration_Proportional`, `WindowDuration_Periods`). Every base and
subclass property carries one; keep new ones to a line, saying what the
parameter does plus any non-obvious consequence (which properties are
vectorizable, what a value of 0 means, which other setting overrides it).

### Display units

Time properties are stored in **seconds** but shown in **milliseconds**. The
conversion is declared per property in `propMeta` and applied only at the GUI
boundary:

```matlab
m.Duration = struct('label','Duration (ms)','format','%.1f ms', ...
                    'limits',[1 10000],'scale',1000);
```

`stimgen.StimType.display_scale(pm)` returns that factor (1 when absent), and
the relation is always:

```text
displayValue = propertyValue * scale
```

Rules that follow from this:

- `label`, `format` and `limits` are all in **display** units. Every numeric
  property except `Fs`, `ApplyCalibration` and `ApplyWindow` renders as an
  expression text field -- even one declared `(1,1)`, such as
  `SweptSine.StartFrequency` -- and that field ignores `format` entirely, so
  every unit is written into `label` (`'Frequency (Hz)'`, `'Onset Phase (deg)'`).
  A level whose unit depends on a setting takes it from
  `stimgen.util.level_unit` (`ClickTrain`, `SoundFile`).
- `build_expression_context_` also returns display units, so an expression
  typed into a millisecond field (`Duration/20`) stays in milliseconds
  end-to-end. `evalPropertyExpression` therefore returns display units and its
  callers divide by the scale before assigning.
- Nothing downstream of assignment changes: `Duration`, `WindowDuration`,
  `ClickDuration` and `OnsetDelay` remain seconds in the object, in
  `toStruct`/`fromStruct`, and in every signal computation.
- Time axes on `plot` and `plot_spectrogram` are drawn in ms to match.

A property whose meaning depends on another property can vary its own scale.
`Tone.WindowMethod` does this: `WindowDuration` is ms under `"Duration"`, but a
percentage or a period count under `"Proportional"` / `"#Periods"`, so
`Tone.propMeta` overrides the entry (dropping `scale`) for those modes.

### GUI change hooks

A `propMeta` entry that varies is only half the job: a widget already on screen
was built from the *previous* metadata. The protected hook

```matlab
on_gui_changed(obj, propName, value)
```

runs after a GUI-driven property assignment and before the signal is rebuilt, and
is where a subclass repairs the widgets that the edit invalidated. Inside it, call

```matlab
obj.refresh_gui_widget('WindowDuration')
```

to re-apply the current `propMeta` entry to that property's live widget — label
caption, tooltip, numeric format and limits, and the value in display units. It is
a no-op when no widget exists, so the hook is safe to reach from headless code.

Both GUI builders participate:

- `create_gui` registers its widgets in `GUIHandles` itself and calls the hook
  from `interpret_gui`.
- A host GUI that builds its own widgets from `propMeta` registers them with
  `set_gui_handles(handleStruct)` and calls `notify_gui_changed(propName, value)`
  after it assigns the property. `stimgen.StimPlayer.on_bank_selection_changed`
  does both, which is why `Tone`'s hook works identically in the bank editor.
  Only one panel can be registered at a time; the most recent caller wins.

Each builder stores the property's label handle in the widget's
`UserData.labelHandle`, along with a `UserData.labelFormat` caption template
(`'%s'` for `create_gui`, `'%s:'` for the StimPlayer panel), so
`refresh_gui_widget` can retitle the label in either layout.

Note the hook fires for GUI edits only. Programmatic assignment stays untouched,
which keeps `fromStruct` from clobbering a loaded value depending on the order in
which properties happen to be restored.

### Unit seams below the GUI

Display scale only governs presentation. When a property's *stored* unit varies,
the conversion belongs in a computation seam instead — never in `update_signal`,
which runs repeatedly and would compound the conversion each time. `Window` calls
the protected

```matlab
d = effective_window_duration_(obj)   % total onset+offset gate length, seconds
```

whose base implementation returns `WindowDuration` unchanged. `Tone` overrides it
to divide by 100 and multiply by `Duration` (`"Proportional"`), or to convert a
per-ramp period count into seconds (`"#Periods"`; doubled, since `apply_gate`
splits the window in half between onset and offset).

### Gate shape (`WindowFcn`)

`WindowDuration` sets how long the onset and offset ramps are; `WindowFcn` sets what
shape they are. It holds the *name* of a window function, and the `Window` getter
resolves it when a gate is actually wanted:

| value | gate |
| --- | --- |
| `"cos2"` (default) | raised cosine, synthesized with `hann` |
| `""` | no taper (`ones`) -- what `ClickTrain` and `TORC` construct with |
| anything else | `feval(name, n)` |

`stimgen.StimType.window_options()` is the catalog the GUIs offer -- `Name`/`Label`
pairs for the single-argument windows (Hamming, Blackman, Blackman-Harris, Nuttall,
Flat Top, Bartlett, Bartlett-Hann, Bohman, Parzen, Triangular, Tukey, Gaussian) plus
the two special values above. `propMeta` renders it as a dropdown in the `Timing`
group at order 35, between `WindowDuration` and `ApplyWindow`, so both generated GUIs
(`create_gui` and `StimPlayer`'s bank editor) pick it up with no further work.

The catalog is what the GUI **offers**, not what the property **accepts**. A name set
programmatically that is not listed -- `kaiser`, `chebwin`, a lab's own window
function -- still gates, and `propMeta` appends it to the dropdown as its own item so
the value stays visible rather than being silently rewritten to whichever item happens
to be first. Windows taking a shape parameter are left off the catalog for the same
reason they are still accepted: `WindowFcn` has nowhere to carry the parameter, so
listing them would present a default as though it had been chosen.

Resolution happens in the getter rather than in a setter, so a bank naming a window
this installation does not have still loads and can be repointed. When the name does
not resolve, is not callable with one argument, or returns the wrong number of
samples, `Window` raises `stimgen:StimType:UnknownWindowFcn`, which
`StimPlayer.format_gui_error_message_` turns into user-facing guidance.

`apply_gate` splits whatever `Window` returns in half -- first half onto the onset,
second half onto the offset -- so a window has to be symmetric to gate symmetrically.
Every entry in the catalog is.


A panel edit is one generation: both GUI generators assign the value with regeneration held
(`hold_updates`) and then generate once. A value the stimulus cannot be generated from is
rolled back and reported.

A subclass whose `propMeta` hides a property in some mode overrides the protected
`is_inactive_property_(propName)` to name the same property under the same condition, starting
from the base call. A property it returns true for is skipped as a variant axis, in the
parameter summary and in `active_user_properties`; it is still serialized. The base class
answers for the `Background*` settings.

### Parameter grouping

Each `propMeta` entry may also declare `group` (`'Waveform'` | `'Level'` |
`'Timing'` | `'Background'` | `'Variant'`, default `'Waveform'`; any other name
is a *custom group* and gets a section of its own, placed after `Waveform` in the order
`propMeta` first names it, so a misspelt canonical name shows up as an extra section
rather than disappearing) and `order` (a numeric sort
key within that group, default last-and-by-declaration-order).
`stimgen.StimType.group_prop_meta(meta)` buckets a `propMeta()` struct into
`{groupName, propNames}` sections in that fixed group order; `create_gui`
flattens the sections into row order, and `StimPlayer`'s bank editor
(`on_bank_selection_changed`) uses them directly as visual sections with
headers. This is how a subclass keeps related controls adjacent even when
one lives in the subclass's own properties and the others are inherited —
`Tone.WindowMethod` tags itself `'group','Timing','order',20` so it renders
between the base class's `Duration` (order 10) and `WindowDuration`
(order 30) instead of drifting off into the `Waveform` section.

`propMeta` may return a different *set* of rows depending on the object's
state: the `Background` group lists only the settings its type uses (one row
for `"None"`). Both generators rebuild their panel when an edit changes that
set — `interpret_gui` for `create_gui`, `set_prop_` for the bank editor — the
same rebuild a `'button'` action gets. `on_gui_changed` can retitle a widget
that exists; it cannot add or remove one.

## Common Public Methods

- `plot`, `plot_spectrogram`, `play` (which auditions `audition_signal`: the stimulus in its background when it has one)
- `get_background`, `get_embedding`, `embedded_signal`, `audition_signal`
- `selected_value`, `active_variant_values`
- `generation_record`
- `current_parameter_summary`
- `toStruct`, `fromStruct`
- `list` (discover available stimulus classes)

## Minimal Example

```matlab
t = stimgen.Tone('Frequency', 4000, 'Duration', 0.1, 'SoundLevel', 60);
t.update_signal();
t.plot();
```

or equivalently, assigning after construction:

```matlab
t = stimgen.Tone;
t.Frequency = 4000;
t.Duration = 0.1;
t.SoundLevel = 60;
t.update_signal();
t.plot();
```

Variant stepping example:

```matlab
t.Frequency = [1000 2000 4000];   % three variants
info = t.set_variant_index(1);
info = t.step_variant(1);
```

## Related Documentation

- [stimgen_overview.md](stimgen_overview.md) — package orientation
- [stimgen_StimCalibration.md](stimgen_StimCalibration.md) — how stimuli consume calibration
- [stimgen_calibration.md](stimgen_calibration.md) — calibration workflow
