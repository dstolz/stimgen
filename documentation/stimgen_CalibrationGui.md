# stimgen.calibration.CalibrationGui

![CalibrationGui in offline mode: the controls column on the left split into Microphone, Calibration, Verification & Equalization and Display sections with every measurement button disabled, empty Response/Spectrum/Transfer Curve plots on the right, and a "No adapter attached" status message in the pinned footer above the Conduction Delay readout](images/CalibrationGui.png)

Source: `+stimgen/+calibration/@CalibrationGui/` (classdef in `CalibrationGui.m`, one method per file, row builders and parameter-dialog utilities in `private/`); its three Options windows are `stimgen.calibration.SettingsDialog`  
Related reference: [stimgen_calibration.md](stimgen_calibration.md)

The screenshot above shows the GUI immediately after construction in [offline mode](#constructor), before `File > Initialize Runtime From Protocol...` has attached an adapter — the calibrate buttons are disabled per [Button Enable Rules](#button-enable-rules) and the status label explains the next step.

CalibrationGui is the standalone calibration UI for the stimgen calibration stack. It owns a `stimgen.calibration.Engine` and provides interactive controls for reference, tone, click, swept-sine, and filter design workflows.

It has no knowledge of any particular hardware or experiment framework. Protocol loading, hardware connection, and adapter construction are delegated to a `stimgen.HardwareHost` supplied by the host application; without one, the GUI runs offline and can still inspect and load saved calibrations.

## What This File Does

The class implements:

1. Constructor wiring (offline default, pre-built Engine, or host-driven).
2. GUI creation (controls, plot axes, menu actions).
3. Delegation of runtime lifecycle to the host.
4. Calibration execution and state/status updates.
5. Load/save for .esgc calibration files.

## Plots

The five axes (waveform, spectrum, and one per measurement tab) are drawn
exclusively by a
[`stimgen.calibration.LiveMonitor`](stimgen_calibration.md#watching-a-run)
attached to them at construction. During a run with **Show Engine Live Plots**
checked, the monitor renders the engine's `LiveUpdate` stream measurement by
measurement — analysed-span shading and clipping limits on the waveform, the
spectrum with harmonic markers and a previous-measurement ghost, and the
transfer curve filling in with a ±1 SD repeat ribbon, required drive voltage
against the `MaxOutputVoltage` ceiling, and progress/ETA in its caption.
Between runs the same monitor draws the committed lookup tables and the last
response, so the live and static views are one rendering, not two.

Every panel is captioned the same way: a short bold title naming what is on
screen (**Response**, **Spectrum**, **Tone sweep 12/40**), with the
measurement's numbers — peak and headroom, SNR/THD and floor, elapsed time
and level span — in a smaller subtitle underneath. That split is what keeps
a metrics-laden caption inside its panel instead of running past it, and the
two are always written together so no view inherits the previous view's
subtitle. The one-word verdicts stay in the title, where they cannot be
missed: **CLIPPING** on the waveform, and **UNRELIABLE** in red on a
conduction-delay probe that should not be trusted.

### Waveform resolution

Time-domain records — the response, the excitation behind it, and the delay
probe's own record — are drawn as a **min/max envelope** by default, at most
`LiveMonitor.MaxPoints` blocks per trace. A calibration record can be hundreds
of thousands of samples, and handing all of them to a line object costs more
than the measurement did; the envelope keeps a redraw the same price whatever
the record length, which is what a per-measurement live update needs.

The envelope preserves every block's **peak**, so a clipped record still reads
as clipped and a transient still shows — what it drops is the shape *within* a
block, which at full-record zoom is below one pixel. That only starts to matter
once you have zoomed in far enough for a block to span several pixels, which is
when **View ▸ Full-Resolution Waveforms** is worth checking: it sets
`LiveMonitor.DecimateWaveforms = false` and redraws the record already on
screen at every sample. It is remembered across sessions as the
`decimateWaveforms` preference.

All three traces follow the one setting (`LiveMonitor.waveform_xy_`), because
they are read against each other — an envelope beside a full-resolution trace
would invite a comparison neither supports.

**Max Output Voltage** feeds both the clipping test and the unreachable-voltage
line. Loading a .esgc re-attaches the monitor to the loaded engine, and closing
the window detaches and deletes the monitor so the engine does not keep
notifying a renderer whose axes are gone.

The waveform panel carries both sides of the rig: the response in volts on the
left axis, and behind it the excitation as a grey shaded area read off a
right-hand **excitation (V)** axis. The two are volts at opposite ends of the
signal path and nowhere near the same size — a drive of a volt or two returns
millivolts at the microphone — so each gets its own scale, and the drive
voltage stays a number rather than a shape.

Both scales are set by the **stimulus**, not by the conduction-delay probe
click at the head of a Calibrate Tones or Test Tones record. The click plays at
the full excitation voltage whatever level the bursts after it are driven at,
so scaled to it a low-level test would flatten every burst against the zero
line. The click is still drawn, and when it runs off the axis the subtitle says
so (`delay probe 0.84 V (off scale)`) so it is not mistaken for clipping; the
peak, RMS and headroom in the subtitle are the stimulus's too. The engine marks
the probe's samples in `Engine.ResponseProbeSpan`, carried to renderers as
`LiveUpdate.ProbeSpan`. **Measure Conduction Delay** marks nothing, because
there the click *is* the measurement, and its record is scaled to it.

Frequency axes are ticked at the 1-2-5 points of each decade and labelled in
**kHz**, so every tick reads as a number a rig is set to instead of as a power
of ten. The click LUT shares that axis where it is drawn beside a frequency
table, and its durations are labelled in milliseconds by the same factor.

### One tab per measurement

The waveform and the spectrum are always on screen — they are the record being
acquired, and watching a run means watching them. Below them is a **tab per
measurement**:

| Tab | Drawn by | Holds |
|---|---|---|
| Tones | Calibrate Tones and Test Tones, then `LiveMonitor.show_calibration` | the tone table against frequency, with the drive voltage each point needs, and under it the distortion and SNR measured at each frequency |
| Clicks | Calibrate Clicks and Test Clicks, then `show_calibration` | the same against click duration |
| Swept Sine | Calibrate Swept Sine, then `show_calibration` | the swept sine table, and under it the deconvolved flatness and group delay beside the impulse response |
| Filter Test | Test Filter, then `LiveMonitor.show_filter_test` | the response with and without the equalizer in dB SPL, and under it each one's deviation from flat against the ripple tolerance |
| Background Noise | Measure Background, via `show_background` | band levels, the broadband and A-weighted level, tonal peaks |
| Conduction Delay | Measure Conduction Delay, via `show_latency` | the click correlation the delay was chosen from, over the probe response |

Each tab owns its own axes, which is the point: they used to share one panel
and take turns on it, so measuring a background threw away the sweep on screen
and a delay probe threw away both. Now every panel keeps whatever was last
drawn on it, switching tabs costs nothing and re-measures nothing, and a panel
with no measurement yet says so (`(no data)`, `(not measured)`, `(not run)`)
rather than sitting blank.

A stimulus tab is not one plot drawn three times: each carries its table on the
abscissa that table is keyed on — frequency, or click duration, which cannot
share one axis honestly — and under it what only that stimulus measures. A
sweep and the test that verifies its table both draw on that stimulus's tab.

**Filter Test** is the one tab that verifies no table, and the reason it is not
on Tones. The test measures the rig twice — once as it is, once through the
equalizer — so what it has to show is the *comparison*, and there is no room
for a second measurement on a panel that already holds a lookup table. Drawn on
the Tones tab it either painted over the tone table or was wiped by the next
redraw of it, and the unfiltered curve was overwritten by the filtered one
halfway through the run. The two curves sit at different absolute levels
(the filtered chirp is renormalized to peak before it is played, as
`apply_calibration` does), which is why the flatness each one is judged on is
read off the deviation plot underneath rather than off the levels above. The
verdict is in the panel title, coloured, with the ripple numbers under it; the
tolerance is the shaded band on the lower plot. It is redrawn from
`CalibrationData.filterTest`, so a test loaded from a `.esgc` is on screen too.

The tab strip is the view selector *and* the readout of which view is up, in
the place the plot is read. That made three controls redundant, and they were
removed: the **Calibration transfer curves** and **Background noise analysis**
toolbar buttons, and the **View ▸ Calibration Transfer Curves / Background
Noise Analysis / Conduction Delay Probe** menu items. `TransferView_` now
*follows* the tab strip instead of driving it — a user's click arrives through
`on_plot_tab_changed_`, and the code's own switches go through
`set_transfer_view_`, so the two can never disagree.

Starting a run brings its own tab forward (`focus_sweep_panel_`, which resolves
the tab through the same `LiveMonitor.stage_panel` map the monitor routes the
live updates with, so the two cannot disagree), so a run is never watched
off-screen; finishing a background capture or a delay probe brings that
measurement's own tab forward.
Nothing else steals the tab — a load, a reset or a redraw leaves the operator
where they were.

The tab which was last selected is remembered across MATLAB sessions as the
`transferTab` preference. Only the selection is: what the panels held belonged
to a session that has ended.


A table's caption gives the date that table was measured. A calibration saved before tables
carried their own date shows when the calibration last changed, and says so. The output
ceiling drawn on a committed table is `Engine.output_ceiling()`, the same line the live sweep
draws. With no measured microphone sensitivity the spectrum's acoustic units are labelled as
resting on the assumed 1 V/Pa.

### Choosing how the plots draw

The toolbar's second group is the quick way to change how the panels draw,
since a display choice is made while reading a plot rather than while setting a
sweep up. Each button toggles one overlay:

| Toolbar button | Also at | Sets |
|---|---|---|
| Previous-measurement ghost | View ▸ Previous-Measurement Ghost | `LiveMonitor.ShowGhost` |
| Drive-voltage axis | View ▸ Transfer Drive-Voltage Axis | `LiveMonitor.ShowVoltage` |
| Log frequency axis | Display ▸ Transfer Plot Log X-Axis | `LiveMonitor.LogX` |

Every one of these is a *mirror*: the state lives on the monitor, and
`sync_display_controls_` is the one writer that pushes it to the toolbar, the
menu and the checkbox together. A change made through any of them therefore
shows on the others, and the toolbar reads as a display readout as well as a
control. Setting a toggle tool's `State` programmatically does not fire its
`ClickedCallback`, which is what keeps the sync from re-entering the handler
that triggered it.

A display option applies to every panel, not just the one on top, so the two
tabs behind are redrawn along with it (`redraw_transfer_panels_`) — a
weighting overlay turned on while reading the noise floor is already there when
you switch to the transfer curves. Switching the ghost off redraws only the
response panels, the ghost being a spectrum object. Switching the
drive-voltage axis off also hides the right-hand axis itself, rather than
leaving an empty scale and a label behind.

### Spectrum y-axis

**View ▸ Spectrum Y-Axis** picks the unit the spectrum panel is drawn in, and
sets the monitor's [`SpectrumUnits`](stimgen_calibration.md#spectrum-units)
property. The items are exclusive checkmarks — one unit at a time — and the
choice applies to the measurement already on screen, so nothing is re-acquired:

| Menu item | Unit | What it answers |
|---|---|---|
| Sound Pressure Level | `dB SPL` | the level the LUT records; the default, and the scale the rest of the GUI is in |
| Spectral Density | `dB SPL/Hz` | how this noise floor compares to another, independent of the analysis window |
| Sound Pressure | `Pa` | the same acoustic quantity in linear pressure |
| Measured Voltage | `V` | what the microphone signal actually is, in the units the input stage is specified in |
| Measured Voltage | `dBV` | the same, as a level — a quiet room and an overloaded preamp are far apart here and identical in dB SPL |
| Voltage Density | `V/sqrt(Hz)` | electrical noise floor in the form a converter or preamp datasheet quotes |
| Relative to Peak | `dB re peak` | shape alone — harmonics and sidebands on a rig whose reference has not been measured yet |

The dB units are drawn on a linear axis and the linear units on a log axis: a
spectrum spans tens of dB whatever it is measured in, and on a linear volts axis
the noise floor lies on the axis with only the fundamental visible.

### Weighting overlays

**View ▸ Weighting Overlay** draws the standard A, B, C and D weighting curves
over each frequency panel, and sets the monitor's
[`Weightings`](stimgen_calibration.md#weighting-overlays) property. The items are
checkable and independent — any combination at once — and **None** clears them.

They annotate a panel rather than replacing it, and every panel that can carry
one gets it: turn A-weighting on while reading the noise floor and it is
already on the transfer curves when you switch tabs. Each panel holds its own
copy of the curve (the monitor's cache keys carry the panel name), so they do
not fight over one object. The Conduction Delay panel has no frequency axis
and takes no overlay. During a run the curve re-anchors as the sweep fills in.

## Constructor

Both inputs are optional and are identified by **type**, not position, so an `Engine` and a `HardwareHost` may be given in either order, either one alone, or as `Engine=`/`Host=` pairs:

```matlab
% Offline mode — no hardware; load/inspect a saved calibration:
gui = stimgen.calibration.CalibrationGui()

% Host-driven — enables File > Initialize Runtime From Protocol:
gui = stimgen.calibration.CalibrationGui(host)

% Pre-built Engine with adapter already attached:
eng = stimgen.calibration.Engine(adapter);
gui = stimgen.calibration.CalibrationGui(eng)

% Both — any of these are equivalent:
gui = stimgen.calibration.CalibrationGui(eng, host)
gui = stimgen.calibration.CalibrationGui(host, eng)
gui = stimgen.calibration.CalibrationGui(Engine=eng, Host=host)
```

Omitting the engine creates a fresh offline one, so a host application never has to pass `stimgen.calibration.Engine()` just to reach the second argument. An empty `[]` is accepted in place of either input, which is what lets a caller forward an optional host unconditionally. Anything else raises `stimgen:calibration:CalibrationGui:invalidArgument`.

If no adapter is attached at construction time, live calibration buttons are disabled until adapter attachment succeeds. The runtime menu actions require a host and raise `stimgen:calibration:CalibrationGui:noHost` without one.

## Creating An Engine

An `Engine` requires an `HwAdapter` for live measurement. stimgen ships `stimgen.calibration.WindowsSoundCardAdapter`; host applications supply their own `HwAdapter` implementation for lab hardware:

```matlab
% Built-in sound card adapter:
adapter = stimgen.calibration.WindowsSoundCardAdapter();
eng = stimgen.calibration.Engine(adapter);

% Or a host-supplied adapter:
adapter = host.calibrationAdapter();
eng = stimgen.calibration.Engine(adapter);
```

For offline use only (voltage lookup from a saved .esgc file):

```matlab
eng = stimgen.calibration.Engine.load('my_cal.esgc');
```

For a Windows sound card workflow:

```matlab
adapter = stimgen.calibration.WindowsSoundCardAdapter(...);
eng = stimgen.calibration.Engine(adapter);
```

Once an engine exists, pass it to `CalibrationGui` or let the GUI create its own via the no-argument constructor and attach hardware from the menu.

## Exact Protocol Requirements For CalibrationGui Compatibility

This section defines the exact requirements for a protocol to be usable with File > Initialize Runtime From Protocol... in CalibrationGui. These requirements are expressed against the abstract `stimgen.HardwareHost` contract; a host application is responsible for satisfying them with its own protocol and interface model.

### Required protocol-level conditions

1. The protocol must load successfully through `host.loadProtocol(path)`.
2. The host must expose at least one hardware interface after loading.
3. At least one interface must be connectable via `host.connect()`.
4. At least one connected interface must be able to produce a working `HwAdapter` through `host.calibrationAdapter()`.

### Required interface capabilities

A compatible interface must expose parameters equivalent to:

1. BufferSize (write)
2. BufferOut (write)
3. x_Trigger (write)
4. BufferIndex (read)
5. BufferIn (read)

If any required parameter is missing, `host.calibrationAdapter()` fails to build a working adapter for that interface.

### Required sample-rate availability

A compatible interface must provide a usable sample rate, surfaced through `HwAdapter.sample_rate()`. If no interface can report a nonzero sample rate, adapter attachment fails with a no-sample-rate error.

### Runtime integration behavior

When initialization is requested, CalibrationGui delegates every hardware step to its `stimgen.HardwareHost`:

1. `host.loadProtocol(path)` — load the protocol.
2. `host.connect()` — connect each interface.
3. `host.setMode("Preview")` — put devices in preview mode.
4. `host.calibrationAdapter()` — obtain an `HwAdapter` for the calibration-capable device.

Choosing *which* device can drive calibration is the host's decision, not the GUI's — `calibrationAdapter()` is free to scan available interfaces in whatever order it chooses and return the first that can build a working adapter.

Practical implication:

- If multiple interfaces exist, ordering matters if the host's `calibrationAdapter()` selects by interface order. Consult the host's documentation for how it picks the calibration-capable interface.

## Non-Compatible Protocol Patterns

CalibrationGui runtime init will not produce a usable adapter when:

1. The protocol contains only software-only interfaces without required buffer/trigger/readback parameters.
2. Hardware interfaces connect, but required calibration tags are absent.
3. Required tags exist but module Fs is unresolved or zero.
4. Interfaces are present but cannot connect at runtime.

## Controls Layout

The left column is a scrolling stack of titled sections above a footer that does
not scroll. Each section holds the settings a step consumes and then the button
that consumes them, so a control is found by what it is about rather than by its
position in one long list:

| Section | Contents |
|---|---|
| Microphone | Reference Level, Reference Frequency, Mic Sensitivity, then Measure Reference beside Measure Background — the two measurements that play nothing — then Measure Conduction Delay |
| Calibration | Normative Value — the level the next sweep's table is anchored to, recorded on that table as `normative_db` so a later edit does not move it — then Calibrate Tones with Iterative Level Refinement beside it, the two optional sweeps below, and Tone Lookup From Swept Sine |
| Verification & Equalization | Test Tones beside Test Clicks — one per lookup table — then Design Filter beside Test Filter, Copy Filter Coefficients across the row below, and the Unity-Gain Noise Level readout under it |
| Display | Show Engine Live Plots, Transfer Plot Log X-Axis |
| Notes | One free-text box, full width — see [Notes](#notes) |
| Footer (pinned) | Stop beside Reset Calibration, then the Conduction Delay readout and the status line |

The whole microphone end of the rig is in one section: what the calibrator
produces, the sensitivity measured from it, and the probe that measures how far
away the microphone is. **Ambient Temperature**, the setting that probe's
distance is read through, is a setting rather than a step and lives with the
probe's own parameters under **Options > Conduction Delay Settings...** — see
[Ambient temperature](#ambient-temperature).

**Iterative Level Refinement** sits beside **Calibrate Tones** rather than on a
row of its own: it is a modifier of the sweep next to it, not a step, and the
pair reads as one line — run tones, refined.

Everything in the footer is there because it is what is needed while a sweep is
running, when the stack may be scrolled anywhere: Stop, the delay the sweep's
analysis windows are being cut with, and the status line. The status line
clips at one line; its tooltip always carries the whole message, which matters
for the test verdicts and background summaries that are wider than the column.

The remaining display options — spectrum y-axis unit, weighting overlays, the
previous-measurement ghost, and the drive-voltage axis — are checkable items on
the **View** menu rather than controls in this column. The four most-used of
them, plus the log frequency axis, are also toolbar buttons; see
[Choosing what the plots show](#choosing-how-the-plots-draw).

Rig facts, acquisition and analysis settings live in their own window, opened
from **Options > Hardware and Analysis Settings...**:

| Group | Contents |
|---|---|
| (top) | Sample Rate readout (read-only, reported by the adapter), Max Output Voltage, AC Couple Acquired Signal |
| Hardware Gain (recorded, not applied) | ADC Gain (dB), DAC Attenuation (dB) — see [Recorded hardware gain](#recorded-hardware-gain) |
| Spectral Analysis | Analysis Window, FFT Length (samples) — see [Spectral Analysis](#spectral-analysis) |

They are set once per rig, not once per sweep, so they earn a window over a
place in the per-sweep column. The measured conduction delay is not among them
— it is re-measured for every acquisition, so it belongs with the run rather
than with the rig, and its readout is in the footer. The window is modal: it
takes the rig's settings out of the main window's way while they are read and
changed, and nothing on the main window is worth reaching from behind a handful
of fields answered in a moment. Its settings push to the engine the moment they
change, rather than when the next run starts, since the window is gone by then.

Each of the three windows carries a **Close** button, and closes on Escape as
well. It only dismisses. Nothing is waiting to be confirmed, because a field is
applied as it is committed, and nothing is staged to be cancelled; modality is
what makes the button matter, since dismissing the window is the way back to
the rest of the GUI.

Modality has one cost, and it is the reason the delay window's own instruction
ends by saying to close it: a measurement cannot be started, or watched, from
behind one of these windows. It also does not make the fields pending. They
still apply as they are committed, because a sweep reads the engine and not the
window, so a value has to be in the engine whether it was the operator or
MATLAB that closed the window it was typed into.

**Options > Conduction Delay Settings...** is the second window, on the same
terms, and holds what the [delay probe](#measuring-it-on-its-own) is run with:

| Setting | Owner |
|---|---|
| Largest Delay to Search (ms) | the GUI — no engine property holds it |
| Clicks in Probe Train | the GUI |
| Ambient Temperature (°C) | `Engine.AmbientTemperature` — see [Ambient temperature](#ambient-temperature) |

These were an `inputdlg` the Measure Conduction Delay button raised on every
press. They are asked once here instead, so the button measures when it is
pressed — the probe is the measurement most often repeated back to back, and a
prompt in front of it made one action into three.

**Options > Excitation Settings...** is the third window, on the same terms —
modal, and pushing each change to the engine immediately rather than at the
next run:

| Setting | Owner |
|---|---|
| Excitation Voltage (V) | `Engine.ExcitationVoltage` — the drive voltage every sweep plays at |
| Tone Rise/Fall Time (ms) | `Engine.ToneRampDuration`, in seconds — see [Tone Rise/Fall Time](#tone-risefall-time) |

Neither setting is a step of its own — both apply to whichever sweep runs
next — which is why they live in a window rather than a row in the Calibration
section, on the same reasoning as Max Output Voltage and Ambient Temperature
above.

Every field and toggle in this column **except Notes and Mic Sensitivity**, all three settings
windows' fields, and the whole display state — spectrum unit, weighting overlays,
ghost, drive-voltage axis, log frequency axis — are remembered across MATLAB sessions as
`StimCalibrationGui` preferences. They are written when the window closes and
after each successful measurement start, and reapplied the next time the
window opens — per field, and only where the engine still holds its factory
default, so settings carried by a supplied engine, or by a loaded or
in-progress calibration, always win over remembered ones.

Mic Sensitivity is left out because it is a measurement of the microphone chain attached
today, not a setting. The engine treats any sensitivity handed to it as known, so a
remembered one -- typed, measured in an earlier session, or read from another rig's file
opened only to look at it -- used to come back in a fresh session as a known sensitivity
that nothing in this session had established. A session now starts with it unknown until
**Measure Reference** is run, a value is entered, or a calibration is loaded.

The settings windows and **Tone Lookup From Swept Sine** refuse changes while a
measurement is running, and put their controls back: a sweep that began with one
excitation voltage, output ceiling, spectral window or AC coupling and ended with another
would not be one measurement. The engine holds each sweep to the excitation voltage it
started with for the same reason.

## Notes

The **Notes** section at the bottom of the controls column is a free-text box
for the operator's own account of the calibration: which speaker and which
microphone, where they stood, what was odd about the rig that day. It is
never parsed, and nothing in the package reads it back into a calculation.

It is the one control in this column that does **not** belong to the window.
It is a view of `Engine.Notes`, written into the `.esgc` by `Engine.save` and
restored by `Engine.load`, so a note comes back with the calibration it was
written about. That is also why it is not a `StimCalibrationGui` preference:
a note about Tuesday's rig must not turn up prefilled on Wednesday's, on a
different bench.

Three consequences follow from that ownership:

- Editing the box writes the engine immediately, and **Save .esgc** commits
  the box again first, so a note typed and then saved with the toolbar button
  — without the box ever losing focus — still reaches the file.
- **Reset Calibration** leaves it alone. It discards measurements; the words
  the operator wrote about the rig are not made wrong by that.
- Loading a calibration replaces it, like every other field the file carries.

The notes are printed at the top of [Print Calibration
Summary](#gui-menu-workflow-current), which is where they are read back most
often.

## GUI Menu Workflow (Current)

File menu actions:

1. Initialize Runtime From Protocol...
2. Recent Protocols (submenu)
3. Attach Adapter
4. Disconnect Runtime/Adapter
5. Load .esgc
6. Save .esgc
7. Recent Calibrations (submenu)
8. Print Calibration Summary — `Engine.describe` on the command window: what
   the tables were measured through, what each one covers, how each
   verification came out, and the [Notes](#notes). Text rather than a dialog
   because it is meant to be copied into a notebook entry, and the same
   report `eng.describe` gives at the prompt. The command window is raised
   after printing, since this window is usually in front of it. Notes are
   committed first, so a note still being typed is in what gets printed. Also
   on the toolbar, as the page-of-text button beside the camera
9. Save Screenshot... — the entire window, controls column included, to a
   PNG/JPG/PDF via `exportapp` (the one capture that includes UI components;
   `copygraphics` and `print` render the axes alone). The folder is
   remembered as the `ScreenshotDir` preference, separately from the .esgc
   folders — screenshots go to notebooks and reports, not the data tree
10. Copy Window to Clipboard — the same full-window capture, onto the system
    clipboard as an image (through .NET, so the full-window form is
    Windows-only; elsewhere the plot area alone is copied via `copygraphics`
    and the status line says so). Also on the toolbar as the camera button

The toolbar's first group mirrors the five non-submenu File actions as push
buttons for one-click access, then two ways of taking the session out of the
window — the summary (a page of text) and the window copy (a camera) — then
the two help links; its second group is the overlay toggles (see [Choosing how
the plots draw](#choosing-how-the-plots-draw)). Both are built by
`build_toolbar_` and neither adds behavior the menus do not have.

The **Help** menu, and the last pair of first-group toolbar buttons, are two
entry points into the one wiki page that documents this window:

| Toolbar button | Also at | Opens |
| --- | --- | --- |
| Question mark | Help ▸ Calibration Quick Start (Wiki) | `QuickStartURL` — the walkthrough from the top: what calibration is and what a rig needs |
| Open book | Help ▸ Guide to This Window (Wiki) | `GuiGuideURL` — the same page at its `#gui-walkthrough-recommended` anchor, the step-by-step tour that names every control |

One page deliberately, because a control is only explicable by the step it
belongs to; two addresses so that neither audience has to scroll past the
other's half. Both go through `open_wiki_page_`, which states the address in a
dialog if no browser could be opened — the address is what is needed either
way. The workflow is maintained on the wiki rather than in a dialog here, so
it cannot drift out of step with the window it describes.

View menu items, all checkable:

1. Weighting Overlay ▸ A / B / C / D, and None
2. Spectrum Y-Axis ▸ one item per `LiveMonitor.SpectrumUnitList` entry, exclusive
3. Previous-Measurement Ghost
4. Transfer Drive-Voltage Axis
5. Full-Resolution Waveforms

Everything on this menu changes *how* the panels draw. *Which* measurement is
being looked at is the plots panel's tab strip (see [One tab per
measurement](#one-tab-per-measurement)); the three menu items that used to
select a view were removed with the shared panel they switched.

The **Options** menu holds the three settings windows described above,
**Hardware and Analysis Settings...**, **Conduction Delay Settings...**, and
**Excitation Settings...** (see [Controls Layout](#controls-layout)). Any one
of them, asked for while it already exists, is brought forward rather than
made a second time.

Recent Protocols and Recent Calibrations each list up to nine most-recently-used
paths (newest first), persisted across MATLAB sessions as `StimCalibrationGui`
preferences (`RecentProtocols` / `RecentCalibrations`). Selecting an entry
re-runs the corresponding action (Initialize Runtime / Load .esgc) with that
path directly, skipping the file dialog. Successful Initialize Runtime and
Load/Save .esgc calls append to the relevant list; selecting an entry whose
file no longer exists removes it from the list instead of failing silently.

Recommended sequence:

1. Initialize Runtime From Protocol...
2. Attach Adapter (optional if auto-attach already succeeded)
3. Measure Reference — put an acoustic calibrator (e.g. PCB CAL150) on the
   microphone and switch it on first; the button prompts to confirm, then
   records for one second without playing anything. Remove the calibrator
   afterwards.
4. Build the tone lookup, one of two ways:
   - Calibrate Tones (direct per-frequency measurement), **or**
   - Calibrate Swept Sine, with the Tone Lookup From Swept Sine option checked
5. Test Tones — play tones at the levels the table says to use and check that
   those levels come back. Do this before trusting a calibration in an
   experiment; it is the only step that measures whether the lookup works
6. Optional: Calibrate Clicks and/or Calibrate Swept Sine. A click table earns
   the same closed loop as the tone table — Test Clicks
7. Optional: Design Filter, then Test Filter to verify it empirically. Copy
   Filter Coefficients exports the taps for use outside stimgen
8. Save .esgc

## Conduction Delay

The Conduction Delay row (in the pinned footer of the controls column, above
the status line) reports the rig's
speaker-to-microphone delay: acoustic propagation plus the converters'
round-trip latency, as one bulk offset. During every Calibrate Tones and
Test Tones run it is measured separately for each acquisition, from a brief
probe click embedded at the head of each played train (see
[the calibration guide](stimgen_calibration.md#step-5--calibrate-tones)) —
per acquisition because that latency is only guaranteed within a record and
need not repeat between records. Each record's burst analysis windows are
shifted by its own measured delay, so levels are measured over the response
rather than over the silence before it arrives.

The readout shows the delay in milliseconds with its equivalent air path at the
speed of sound for the [ambient temperature](#ambient-temperature), as a sanity
check: a value far from the actual microphone distance means converter latency
dominates, which is normal for some devices but worth knowing. The speed is
carried on the reading itself, so a temperature changed afterwards does not
restate an old measurement as a distance it never implied. It updates as each
acquisition's probe lands (the GUI listens to the
engine's observable `ConductionDelay` property), not when the run finishes,
and being in the footer it stays in view however the stack is scrolled.
**Measurement unreliable** in red means the last record's click response was
not clearly above the noise or could not be aligned within the search bound
(`GapDuration`); that record then falls back to whole-record
cross-correlation and its analysis windows may include pre-response samples.
`Not measured` simply means no tone run has happened yet — clicks and swept
sine runs do not probe, because neither cuts per-burst windows.

### Measuring it on its own

**Measure Conduction Delay**, at the bottom of the Microphone section, probes
the rig for that same delay without running a sweep: it plays a brief click,
times the response, and reports the result in a dialog. It asks nothing of the
calibration — no reference, no lookup table, only an attached adapter — so it
is also the quickest check that a rig is wired up and audible before anything
is calibrated.

The button measures as soon as it is pressed. Its two parameters are set from
**Options > Conduction Delay Settings...** instead, and remembered between
sessions:

| Setting | What it does |
|---|---|
| Largest Delay to Search (ms) | Upper bound of the correlation search, 50 ms by default. A rig whose delay exceeds it cannot be measured at all, which is the one thing a failed probe asks to have raised |
| Clicks in Probe Train | 1 by default. More clicks buy signal in a noisy room, but a delay near the click spacing aliases — raise it only when one click's response is too weak to find |
| [Ambient Temperature (°C)](#ambient-temperature) | The air temperature the delay is turned into a distance through |

The probe is the one measurement worth repeating back to back — move the
microphone, measure again — which is why nothing stands between the button and
the measurement. Take the acoustic calibrator off the microphone and leave the
speaker and microphone where an experiment has them before pressing it; the
settings window carries that reminder.

The dialog reports the delay in milliseconds and samples, the sample rate it
was measured at, and the air path it corresponds to at the speed of sound for
the [ambient temperature](#ambient-temperature), followed by the evidence
behind it: the click response peak against the record's noise, and the
correlation at the chosen lag. The path is an upper bound on the
speaker-to-microphone distance rather than a measurement of it — the
converters' round-trip latency is inside the delay and cannot be told apart
from time of flight.

The **Conduction Delay** tab draws that evidence at the same time and comes to
the front (whether or not **Show Engine Live Plots** is on, since this
measurement is a diagnostic and not a sweep):

- the **click correlation** over every lag searched, normalized to its own
  peak. A single narrow spike is a delay worth trusting; a broad hump or a
  second comparable peak means a room, a resonance or an aliased click train,
  and the reading should be repeated before it is used
- the **detection threshold**, the largest peak of the correlation at negative
  lags — measured just before the excitation played, so noise by definition.
  The measured delay is the first causal sample of the correlation that rises
  above this line: the direct arrival's onset, not the correlation's maximum,
  which speaker ringing or a reflection can pull later than the arrival and
  overstate the delay (and the distance read from it)
- the **probe response** in volts on the right-hand axis, on the same lag axis
  — lag 0 is the moment the click was played — so the arrival the correlation
  points at is visible as a waveform rather than inferred
- the **detection floor**, ten times the region's robust noise, which the
  response peak had to clear for the reading to be trusted
- vertical rules at the **measured delay** and at the **search bound**

A valid reading is drawn zoomed around its own peak, with a fixed slice of the
pre-click record beside it for the flat baseline the arrival is read against; a
failed one is drawn out to the bound, because a correlation still climbing
where the search stopped is the signature of a delay larger than the bound. The
title states the reading, or **UNRELIABLE** in red when there is none. The
panel keeps the last probe of the session — nothing else draws over it — so it
is one tab click away for as long as the window is open. Nothing saves it: it
belongs to the probe, not to the calibration.

A probe that fails says which of the two ways it failed, because they call for
different fixes: **no click response** means nothing came back above the
record's own noise (check that the speaker is driven and the microphone
connected and powered, and raise Excitation Voltage if the rig is simply
quiet), while **response found, but no delay within the bound explains it**
means something came back that no lag inside the search bound aligns — the true
delay is larger, so raise the bound and measure again.

Nothing consumes this reading. A tone calibration or tone table test measures
its own delay for every acquisition, for the reason above; this probe reports
the rig, and the readout it writes is replaced by the next run's.

## Ambient Temperature

The Ambient Temperature field (Options > Conduction Delay Settings...) is
entered in **degrees Celsius** and sets `Engine.AmbientTemperature`, and
through it `Engine.SpeedOfSound`:

$$c = 331.3\sqrt{1 + \frac{T}{273.15}}\ \text{m/s}$$

which is 343.2 m/s at the 20 °C default — the value that was hardcoded
before this was settable, so a rig that never touches it keeps the numbers it
always reported.

One unit everywhere: the field, the delay probe's dialog and status line, the
probe panel's title, `Engine.describe`, the log, `Engine.AmbientTemperature`, the
`.esgc` file and the `temperature_c` field of a conduction-delay reading are all
Celsius. (The window used to enter and display Fahrenheit while the engine and
its reports used Celsius; the stored value was always Celsius, so nothing saved
changes meaning.) The `StimCalibrationGui.AmbientTemperature` preference is the
engine value verbatim, in Celsius, as it always was.

Every distance this package derives from a time of flight is computed at that
speed, and nothing else is:

- the air path a conduction delay implies, in the footer readout, the probe
  dialog, and the probe's own panel
- `path_difference_m` for each reflection found in a swept-sine impulse
  response ([swept sine](stimgen_SweptSineCalibration.md))

No measured level depends on it, and neither does any delay or arrival time —
only the distance those times are read as. Sound gains about 0.6 m/s per
degree C, so a setting 6 °C away from the room puts about 1% of error on a
distance; that is worth setting for a rig where the mic distance is being
checked against a tape measure, and not worth agonizing over otherwise.
Humidity is not modelled: at room temperature it contributes a few tenths of a
percent, less than the thermometer's own error.

The temperature is saved in the `.esgc` file, because the reflection distances
in a saved analysis were computed with it — loading the file without it would
restate them at whatever the loading rig happens to be set to. A file written
before this setting existed loads at 20 °C, which is what its distances
were computed at.

## Recorded hardware gain

**ADC Gain (dB)** and **DAC Attenuation (dB)**, in the Hardware and Analysis
Settings window, set `Engine.AdcGain` and `Engine.DacAttenuation`. They are the
only fields in this GUI that change nothing. Type in what the rig's input stage
and output attenuator are set to; the numbers travel into the `.esgc` file, the
`toStruct`/`saveobj` of a `stimgen.StimCalibration`, and nowhere else.

Nothing reads them back, and nothing should. A calibration measures the chain as
it stands, so whatever gain the amplifier and attenuator were set to is already
inside every voltage and level the sweep recorded. Applying either number again
at lookup time would double-count it and put every stimulus off by that many dB.
The group's heading says *recorded, not applied* for that reason: a gain field on
a calibration window otherwise reads as one that is applied.

What they buy is the one thing a finished table cannot be checked against
afterwards — the knob positions it was made at. A table that comes back 6 dB low
next month is a different question if the file says the input stage was at 20 dB
and the amplifier is now at 26.

Both default to **0 dB**, the neutral setting, and are remembered per rig in the
GUI's preferences alongside Max Output Voltage, so they only have to be typed
when the rig changes. A calibration saved before these fields existed loads at
0 dB as well — that value means "no gain recorded" as much as it means unity, and
the two cannot be told apart, which is the price of a neutral default over a
blank one.

## AC Couple Acquired Signal

The AC Couple Acquired Signal checkbox (in the Options > Hardware and Analysis Settings... window) sets `Engine.AcCoupleResponse` the moment it changes. With the box checked, every record the engine acquires is high-passed at `Engine.AcCoupleFrequency` (fixed at its 20 Hz default; not exposed in the GUI) before anything is computed from it — the reference, the background, the tone and click sweeps, the swept sine, and both verification runs.

Check it when the input stage carries a DC offset or a wandering baseline. Either adds to the measured RMS (so levels read high, most visibly on quiet points), biases the cross-correlation that segments a tone-burst train, and puts low-frequency energy in the spectrum that leaks into the lowest analysis bins. Drift is the case a plain mean subtraction cannot reach: wander over a record averages to nearly nothing, so subtracting the mean leaves it entirely in place.

Semantics to be aware of:

- **Set the corner well below the lowest frequency you calibrate.** The filter is a second-order Butterworth, so the response is already down about 3 dB at the corner itself and rolls off below it. 20 Hz is the default and suits an audio rig; raise it to sit above mains hum, lower it if the calibration reaches into the low tens of Hz. A corner at or above Nyquist is skipped with a message rather than applied.
- **It shifts nothing in time.** The filter runs forwards and backwards (`filtfilt`), so the per-burst analysis windows and the conduction-delay probe still find the response where they expect it. A causal high-pass would move it out from under them.
- **It applies to what is measured next, not to what is already stored.** Checking the box does not re-analyze or redraw the record already on the waveform panel; re-run the measurement. Existing tables are not re-analyzed either, so a table measured with it off and one measured with it on should not be mixed.
- **The waveform panel title says what happened to the record**, so the setting's effect does not have to be judged by eye: `AC coupled 20 Hz (DC 12.34 mV removed)` whenever the option acted on the record, and `DC 12.34 mV` when an offset is still there and is worth more than 1% of the peak — the reading that tells you the option is worth turning on. Neither clause appears when the record is centered and nothing was removed.
- The record's mean is removed before it is filtered, and both happen *after* the trailing buffer padding is trimmed. Trimming still sees the zeros that mark the padding, and the filter never has to settle across a large DC step at the record's edges — which it would ring on for far longer than its padding covers, right where the delay-probe click sits. A record too short to filter at all keeps the mean removal alone and says so in the title.
- Measure Background is the one step it does not change the analysis of. That analysis already removes each record's mean and reports it as `dc_offset_v` acquisition health, and its band levels are meant to describe the floor the room actually has — so it is handed the record as acquired whatever this setting says. Only the displayed record follows the option.
- Like the other parameters both reach the engine when a run is started, and both are persisted in the `.esgc` file, so a loaded calibration records how its records were conditioned. A file saved before this replaced the older Demean Acquired Signal option loads with AC coupling on at the default corner if demeaning had been on.

## Spectral Analysis

The Spectral Analysis group of the Hardware and Analysis Settings window sets
`Engine.SpectralWindow` and `Engine.SpectralFftLength`, which together decide
how an acquired record is turned into a spectrum. Every level this package
reads out of a transform goes through them: the tone measurement written into
the LUT (`Engine.spectral_rms`), the SNR and noise floor, the THD and harmonic
levels, the background Welch analysis, and the spectrum panel.

**Analysis Window** is the taper applied to the record.

| Choice | What it is for |
|---|---|
| Auto (per measurement) | *Default.* Each measurement keeps the window suited to it — flat top where a level is being read, Hann where a noise floor is being averaged. This is what every calibration was measured with before the setting existed. |
| Flat top | Amplitude accuracy: a tone lands within about 0.01 dB of its true level wherever it falls between bins. Pays with a wide main lobe that cannot separate close components. |
| Hann / Hamming / Blackman / Blackman-Harris | Progressively more leakage suppression at progressively worse amplitude accuracy. Reach for these when what matters is telling a component from the floor around it rather than reading its level exactly. |
| Rectangular (none) | No taper: the narrowest main lobe and the worst leakage. Correct only for a signal that is exactly periodic in the record. |

**FFT Length (samples)** is how many points the transform runs over.

- `Auto (next power of 2)` — *default* — uses the next power of two at or above
  the record length, which is the resolution the record itself supports.
- A chosen length is a **floor**, not a replacement. It can only zero-pad
  further; it never truncates, because a transform shorter than the record
  would make MATLAB wrap the record modulo the transform length and fold one
  part of the signal onto another. Choosing 1024 for a 48000-sample record
  therefore does nothing.
- Padding buys finer bin spacing, which places a peak more precisely and
  smooths the spectrum's shape. It does not resolve anything the record did not
  already contain.
- A length that is not one of the offered powers of two — set by script, or
  restored from a `.esgc` saved that way — is added to the list and shown as
  itself rather than snapped to a neighbour.

Semantics to be aware of:

- **Both apply to what is measured next, not to what is already stored.**
  Changing either does not recompute any lookup table; those numbers are what
  their own measurement found. A table measured under one window and one
  measured under another should not be mixed.
- **The spectrum panel follows the same settings**, so the peak on screen is
  computed the way the tabulated number was. The panel *is* redrawn when the
  setting changes, since it is re-analysing a record it still holds. A record is
  drawn with the settings its own measurement carried, not with whatever is
  currently selected, so changing a setting after a run does not silently
  restate what that run found.
- **Changing the window changes measured levels**, which is the point but is
  worth stating: reading a 4 kHz tone with Hann instead of flat top moves it by
  roughly 0.2 dB, and rectangular moves it much further. The default exists so
  that a rig's existing numbers do not shift underneath it.
- **Both are persisted in the `.esgc` file**, so a saved calibration records how
  its tables were analysed. A file written before these settings existed loads
  with the automatic behavior, which is what it was measured under.
- Both are also `StimCalibrationGui` preferences, restored the next time the
  window opens — subject to the same rule as every other engine setting: only
  where the engine still holds its factory default.

## Tone Lookup From Swept Sine

The Tone Lookup From Swept Sine checkbox sets `Engine.ToneLutSource` ("tone" unchecked, "swept_sine" checked). It changes where tone lookups are *served from*, not what is stored: with it checked, `compute_adjusted_voltage("tone", ...)` — and therefore every StimType whose `CalibrationType` is `"tone"` (e.g. `Tone`), plus the `"filter"`/`"noise"` lookups anchored to the tone table — reads the swept sine LUT instead of the direct tone table. Both calibrations are on the same SPL/voltage scale, so the two sources are interchangeable at lookup time.

Semantics to be aware of:

- **While checked, the swept sine calibration overrides any direct tone calibration.** The direct tone table is not deleted — unchecking the box restores it instantly.
- If no swept sine data exists yet, the direct tone table still serves lookups (the option is a preference, not an error), and takes effect as soon as a sweep is run.
- The choice takes effect immediately when toggled, and is persisted in the `.esgc` file, so a calibration saved with it checked drives Tone stimuli from the swept sine table wherever that file is loaded.

## Tone Rise/Fall Time

The Tone Rise/Fall Time field, in **Options > Excitation Settings...**, sets `Engine.ToneRampDuration` — the per-edge onset/offset ramp every tone burst is gated with in `build_tone_sequence_`, the one chokepoint every tone-burst measurement goes through: Calibrate Tones, Test Tones, and therefore refine_tones (which replays the table through `test_tones`). It has no effect on clicks or the swept sine, neither of which builds a burst train through it.

The field is in milliseconds; `Engine.ToneRampDuration` stores it in seconds, per edge. A raised-cosine (cos²) window of twice that length brackets each burst — split evenly across onset and offset — clamped to a quarter of the burst duration so the two ramps never overlap on a short burst. The default, 5 ms, is the fixed edge this class used before the setting existed, so a rig that never touches it keeps measuring bursts shaped the way it always has.

A longer ramp suppresses the broadband click transient a hard edge would put into the spectrum, at the cost of steady-state signal left to average the level over on a short burst; a shorter ramp recovers that signal when `BurstDuration` (set in the Calibrate Tones/Test Tones dialogs, not here) is itself short. Like Excitation Voltage, which shares its window, it is a setting a sweep is run at rather than a step of its own: it pushes to the engine the moment it changes and takes effect on the next tone measurement — not retroactively on a table already built — and is persisted in the `.esgc` file: **a table measured with one ramp and a test run with another should not be mixed**, since `test_tones` is verifying the shape of the burst that made the table only when the two agree.

## Iterative Level Refinement

With this checkbox (beside Calibrate Tones) checked, each tone or click
sweep is followed by `Engine.refine_tones`/`refine_clicks`: the finished table is
tested at its **own** points — each played at the drive voltage the table asks
for, through the same `test_tones`/`test_clicks` pathway that scales a real
stimulus — and every reliably measured point is corrected from the level error
that comes back (`e` dB high → stored voltage scaled by `10^(-e/20)`). Passes
repeat until a test lands every point within the target accuracy or the pass
limit is reached.

This buys absolute accuracy the one-shot sweep cannot: the sweep measures at the
excitation voltage and the table then assumes output scales as `20*log10` of
drive voltage, so any compression between those operating points becomes a level
error the refinement measures and removes. The sweep dialog collects the pass
limit and target while the box is checked; the refinement runs at the Normative
Value level with the sweep's repeat count.

Guarantees, all inherited from the Engine methods:

- A correction is never applied after the final test pass, so the committed
  table is always one a test just verified.
- Stop (or any error) restores the unrefined table; refinement is atomic like
  every other run.
- Points unreachable at the normative level or below the SNR floor are left
  uncorrected and reported.
- The refinement record is stored inside the refined table
  (`CalibrationData.tone.refinement` / `.click.refinement` /
  `.swept_sine.refinement`) and travels with the `.esgc`.

The status line reports the converged/not-converged verdict with the worst
residual; non-convergence also raises an alert, since the usual cause —
measurement spread larger than the target — has its own remedies (more
averages, or a looser target). Like every tone lookup, the refinement follows
Tone Lookup From Swept Sine, so with that checked it corrects the swept sine
table. The checkbox itself is a GUI preference (`iterativeCalibration`), not an
Engine setting.


Stopping during the refinement leaves the sweep's table stored as measured, unrefined; the
status line says so and the plots are redrawn from what the engine holds. The report names
the table that was corrected, which is the swept-sine table when Tone Lookup From Swept Sine
is on, and its alert lists points left alone because their test recording clipped or their
correction would have passed the output ceiling.

## Calibration Parameter Dialogs

Every run that takes parameters — Measure Background, Calibrate Tones, Calibrate Clicks, Calibrate Swept Sine, Test Tones, Test Clicks and Design Filter — asks for them in a small modal window **before** the run starts. The fields are typed: numbers are numeric edit fields with limits (an out-of-range entry is refused as it is typed), fixed choices are dropdowns, and only a list of numbers is a text field, accepting numbers or a MATLAB expression. OK checks every field, and anything the run would refuse is reported in red in the window, which stays open to be corrected; Cancel or Escape runs nothing. Only then does the window enter the busy state, so a typo is never reported as a red Calibration Error after the button has been pressed. (These replaced six free-text `inputdlg` prompts that were raised inside the busy state.) Each field's tooltip says what it takes. The values are remembered as MATLAB preferences between sessions; a stored value a field would not accept falls back to the default.

For tones and clicks, the dialog collects:
- Frequency vector in Hz / click-duration vector in **milliseconds** (as a comma-separated or `linspace`/`logspace` expression). Duplicates are dropped by the engine, with a warning, before anything is played
- Repeat count (default 1). For clicks this is averages per point; for tones it is passes over the pregenerated burst train, which amounts to the same thing per frequency
- With **Iterative Level Refinement** checked, two more fields: the refinement's maximum test passes (default 3) and its target accuracy in dB (default 1). See [Iterative Level Refinement](#iterative-level-refinement)

For swept sine, the dialog collects:
- Chirp duration in **milliseconds** (default 1000)
- Frequency vector (optional override)
- Repeat count (number of chirp captures to average; default 4)

Durations are entered in milliseconds and converted to seconds before reaching the `Engine`, whose `calibrate_clicks` and `calibrate_swept_sine` signatures are unchanged and still take seconds. The stored preferences use `clickDurationsMs` and `sweptSineDurationMs` keys, so values remembered from a pre-milliseconds session are not silently reinterpreted.

The repeat count is passed directly to `Engine.calibrate_tones`, `Engine.calibrate_clicks`, or `Engine.calibrate_swept_sine` as the `repeatCount` argument.

Leaving the click-duration vector blank uses the `Engine` default, an octave series from 0.01 ms to 5.12 ms. It is specified in duration rather than sample counts, so the same sweep is requested regardless of the rig's sample rate. Durations that do not reach one sample at the current `Fs` cannot be rendered and are dropped before the sweep starts, with the skipped values logged; a vector in which none are resolvable raises `stimgen:calibration:Engine:unresolvableClickDurations`.

## Progress Line

While a run is in progress the status line names it and, after it, how far it has got — `Running tone calibration...  Tone 12/40, pass 1/3 (28%)` — updated per measurement **whether or not Show Engine Live Plots is on**, so a multi-minute sweep with live plots off is not a static line. It reads `Engine.RunProgress`, an observable property every sweep and test updates per measurement independently of `ShowLivePlots` (which still gates the costlier `LiveUpdate` payloads). A refinement's passes show as `Tone test` progress, since that is what each pass runs.

## Measure Background

Measure Background records the rig with nothing presented and characterizes what
comes back. Like Measure Reference it plays nothing — it acquires through
`HwAdapter.record` — but where that step is scaling the microphone, this one is
measuring the floor every later measurement sits on top of. Run it after Measure
Reference, with the calibrator off the microphone: without a reference the levels
are volts wearing a dB SPL label.

A parameter window collects the record duration (default 2 s), how many records to take
(default 3), and how far a spectral peak must stand above the local floor to be
called tonal (default 6 dB). All three are remembered between sessions. The run
is cancellable with Stop.

`Engine.measure_background` power-averages the records' spectra and reports:

- **broadband level**, unweighted and A-weighted — the gap between them says how
  much of the noise is where hearing actually is;
- **fractional-octave band levels** (third-octave by default), the form a noise
  floor is comparable in and the form to read a stimulus spectrum against;
- **tonal components** — narrowband peaks against a running-median local floor,
  with sub-bin frequency refinement, plus whether they line up with 50 or 60 Hz
  mains harmonics;
- **acquisition health** — DC offset, crest factor, headroom to full scale, and
  whether the input is sitting on its quantization floor;
- **stability** — the spread of the per-record levels, which is what says whether
  a single number describes the room at all.

The **Background Noise** tab is drawn by `LiveMonitor.show_background` and
comes to the front: the 1/12-octave spectrum behind, the analysis bands on top,
the A-weighted bands alongside, the broadband level across, and the tonal
components marked and labelled. It has its own axes, so a sweep already on the
Transfer Curves tab is untouched and still there afterwards. A dialog gives the
numbers that are awkward to read off a curve, and the status line carries the
headline. Findings — clipping, a quantizer-limited
input, an unsteady room, mains hum, a floor close to the normative level — turn
that dialog into a warning and are listed in it.

The result is stored in `CalibrationData.background` and saved in the `.esgc`, so
a calibration file records the noise floor its tables were measured over.
`CalibrationTimestamp` is deliberately left alone: a background capture does not
re-date the transfer measurements. A file holding only a background capture is
saveable, and loads with its timestamp reported as unknown.

## Test Tones

Test Tones is the closed loop on the tone calibration: `Engine.test_tones` asks
the lookup table what voltage a given frequency needs for a given dB SPL, plays
a gated burst at exactly that voltage, measures what came back, and reports the
difference. The drive voltage comes from `compute_adjusted_voltage` — the same
call `StimType.apply_calibration` makes when it scales a `Tone` — so what is
verified is the level normalization a real stimulus gets, not a reimplementation
of it. Which table is tested follows Tone Lookup From Swept Sine.

The dialog collects a frequency list, a level list, and an average count, all
remembered as preferences. Both lists may be left empty, which is the
recommended way to run it:

| Field | Empty means | Why |
|---|---|---|
| Test frequencies (Hz) | geometric midpoints between successive LUT points, at most 15 | These are the frequencies the sweep never measured. At the LUT's own frequencies the interpolant reproduces the measurement by construction, so testing there proves nothing; halfway between two points is where `makima` is doing all the work |
| Requested levels (dB SPL) | Normative Value and 10 and 20 dB below it | One level only checks the table. Three check the other half of the model — that level scales as 20·log10 of drive voltage away from `NormativeValue` |
| Number of averages | 2 | A second pass gives the ±1 SD ribbon, which is the only evidence on screen that a point converged rather than drifted |

The status line reports the verdict, the worst error and where it occurred, and
the mean bias, against the pass tolerance (default 3 dB). A failure raises an
alert; the shape of the error says what to fix:

- **A uniform bias at every frequency and level** — the reference measurement
  moved since the sweep. Re-run Measure Reference. (Normative Value cannot cause
  this: each table records the level it was solved for, and lookups scale from
  that, so editing the field after a sweep changes only the next sweep.)
- **Errors at scattered frequencies, small elsewhere** — the table is too sparse
  to interpolate through a response with structure between its points. Re-run
  Calibrate Tones with a finer frequency list.
- **Errors that grow with level** — the rig is running out of range. Check
  `results.clipping` and the drive voltages against Max Output Voltage.

Points whose required drive exceeds Max Output Voltage are skipped rather than
played — they would clip, and clipping measures the amplifier, not the table.
They are counted in the status line and listed in `results.skipped`, never
dropped silently. Points that come back below the SNR floor (default 10 dB) are
measured but excluded from the verdict, since noise reads *high* and would fail
the test for something the table did not do. Clipped points are kept in the
verdict: clipping reads low, and a level the rig cannot deliver cleanly is a
level the calibration does not deliver.

The full result is stored in `CalibrationData.toneTest`, so a saved `.esgc`
carries the evidence that its tone table reproduces the levels it promises. The
run is cancellable with Stop. With live plots on, the transfer panel fills in
the measured level against frequency one requested level at a time — a correct
table draws a flat line at the level under test.


The status line also says how many measured points the verdict rests on, and how many were
below the SNR floor and so not judged. During the test the reference line on the panel is the
level under test, not the normative level.

## Test Clicks

Test Clicks is the same closed loop on the click calibration: `Engine.test_clicks`
asks the lookup table what voltage a click of a given duration needs for a given
dB SPL, plays one click at exactly that voltage, measures its peak the way
Calibrate Clicks measures one, and reports the difference. The drive voltage comes
from `compute_adjusted_voltage("click", …)` — the same call
`StimType.apply_calibration` makes when it scales a `ClickTrain`.

The dialog collects a duration list (in milliseconds, as the click sweep's does),
a level list, and an average count, all remembered as preferences. Both lists may
be left empty:

| Field | Empty means | Why |
|---|---|---|
| Test click durations (ms) | geometric midpoints between successive LUT durations, at most 10 | The durations the sweep never measured, where `makima` is doing all the work; at the LUT's own durations the interpolant reproduces the measurement by construction |
| Requested levels (dB peSPL) | Normative Value and 10 and 20 dB below it | Checks that level scales as 20·log10 of drive voltage away from `NormativeValue`, not just that one point of the table is right |
| Number of averages | 2 | A second pass gives the ±1 SD ribbon |

There is no burst schedule and no conduction delay to resolve: a click is brief
and broadband, so the peak of the record is the peak of the click wherever in the
record it landed. Durations below one sample at the current rate are dropped with
a message, the same floor Calibrate Clicks applies; unreachable and
noise-dominated points are treated exactly as in Test Tones. Expect short
durations to be the first to fall below the SNR floor at low requested levels —
they put little energy into the room — and to be reported as excluded rather than
failed.

The status line reports the verdict, the worst error and the duration it occurred
at, and the mean bias against the pass tolerance (default 3 dB); the full result
is stored in `CalibrationData.clickTest`. With live plots on, the transfer panel
draws measured level against click duration in µs, one requested level at a time.

## Filter Design Dialog

Design Filter asks for the equalizer design options before running, in the same kind of typed window (the source, design method, interpolation and frequency scale are dropdowns), and remembers them as preferences the same way. Each field maps onto one `Engine.design_filter` argument — see `stimgen_calibration.md` for what they do:

| Field | Argument | Default |
|---|---|---|
| LUT source | `source` | `auto` |
| Number of coefficients | `NumCoefficients` (omitted when 0) | `0` |
| Design method | `DesignMethod` | `freqsamp` |
| Interpolation | `Interpolation` | `pchip` |
| Frequency scale | `FrequencyScale` | `log` |
| Fractional-octave smoothing | `SmoothingOctaves` | `0` |
| Maximum correction depth | `MaxCorrectionDb` | `Inf` |
| Frequency range | `FrequencyRange` (empty = LUT span) | empty |
| Design sample rate | `SampleRate` (0 = hardware rate) | 0 |

**Design sample rate** is how a calibration measured on one rig produces a filter for another. The LUT is in Hz and volts and holds at any rate, but the taps fitted to it only realize the designed response at the rate they were cut for — run a 200 kHz design at 100 kHz and every correction lands an octave low. The field's label names the attached hardware's rate so leaving it at 0 is the obvious choice; with no adapter attached a rate is required (OK refuses 0), which is what makes offline redesign of a loaded `.esgc` possible. See [Changing The Design Sample Rate](stimgen_calibration.md#changing-the-design-sample-rate).

Designing for a rate other than the attached adapter's is reported in red on the status line, and the **Sample Rate** display then reads e.g. `100000 Hz (filter designed at 200000 Hz)` in red for as long as the mismatch stands — including after loading a `.esgc` whose filter was cut elsewhere. Test Filter refuses such a filter rather than reporting the rate error as a design failure.

The status line reports the resulting tap count, correction span and design rate, and the design opens in `fvtool`. Each design replaces the fvtool window left by the previous one, so tuning by repeated redesign does not accumulate windows.

## Test Filter

Test Filter verifies the equalizer empirically with `Engine.test_filter`, regardless of whether the filter was designed from the tone table or the swept sine: the sweep is played raw and again through the filter, both responses are measured against the raw chirp, and the flatness of the equalized response is compared to the speaker's own. The status line reports the ripple before and after against the pass tolerance (default 6 dB peak-to-peak), a failure raises an alert with redesign advice, and the full result is stored in `CalibrationData.filterTest` so the saved `.esgc` records that its filter was verified.

The run is cancellable with Stop, and with live plots on the transfer panel fills in as the measurement proceeds — the raw response first, then the flattened one.

## Copy Filter Coefficients

Copy Filter Coefficients puts the current equalizer's FIR taps (`tf(CalibrationData.filter)`) on the system clipboard as plain text: one coefficient per line, printed `%.17g` so a double round-trips exactly, CRLF-terminated on Windows. Nothing else is in the text — no header, no brackets, no separators — so it pastes as-is into an RPvds coefficient file, a spreadsheet column, MATLAB's `[ ]`, or another language's array literal.

The tap count and the rate the filter was designed for go to the status line rather than into the clipboard, since a filter only realizes its designed response at the rate it was cut for and the text has to stay purely numeric. The button needs no adapter — it reads taps that already exist, so a `.esgc` loaded on a machine with no rig attached is still exportable. A non-FIR filter (nothing `design_filter` produces) is reported on the status line instead of copied, having no single tap list.

## Unity-Gain Noise Level

Under Copy Filter Coefficients, the **Unity-Gain Noise Level** readout reports what the exported taps do to a level once they run in hardware: the dB SPL a 1 V RMS spectrally white source produces at unity hardware gain after passing through the equalization filter, followed by the factor (×) that scales it down to the Normative Value level. Both come from `Engine.filter_level_reference(1)`.

The number exists because `design_filter` produces a shape-only filter and `apply_calibration` renormalizes after filtering — in software the filter's insertion loss never reaches the output level. A hardware chain that runs the taps itself (an RPvds FIR component, for instance) has no renormalization step, so its gain stage must be anchored to this readout rather than to the lookup table alone. Multiply the filtered signal — or the taps themselves, before loading them — by the scale, and a hardware gain of `10^((level − NormativeValue)/20)` then plays the source at `level` dB SPL, on exactly the convention `apply_calibration` uses for an RMS-normalized noise stimulus.

The readout assumes a 1 V RMS white source, for which the filtered RMS has a closed form; a source that is shaped, band-limited before the FIR, or generated in software should be passed to `Engine.filter_level_reference` as its actual waveform instead. The value refreshes with every filter design, calibration load, and Normative Value edit, and the same figures are appended to the status line when a design completes. `Not designed` means there is no filter, or no tone/swept-sine table to anchor it to.

## Reset Calibration

Reset Calibration discards `Engine.CalibrationData` (tone/click/swept-sine tables, any designed filter, and any background capture), the last response record, and the calibration timestamp, then redraws the plots empty via `Engine.reset_calibration()`. Every tab is redrawn, each to its own "no data" state; the tab in front stays in front, since a reset changes what the panels hold rather than which one is being read. If a calibration is currently loaded, it prompts for confirmation first.

Everything else is left untouched: the attached adapter, the loaded protocol/host, and every persistent Engine parameter — Reference Level, Reference Frequency, **Mic Sensitivity** (including one set by Measure Reference), Normative Value, Excitation Voltage, Tone Rise/Fall Time, Max Output Voltage, AC Couple Acquired Signal and its corner, Show Engine Live Plots, and Tone Lookup From Swept Sine. Use it to redo a calibration run from scratch without re-attaching hardware or re-measuring the microphone.

## Button Enable Rules

1. Measure Reference, Measure Background, Calibrate Tones, Calibrate Clicks, Calibrate Swept Sine, Measure Conduction Delay: enabled only when Engine.Adapter is attached. The delay probe needs nothing beyond that — no reference and no lookup table — so it is available from the moment there is hardware.
2. Test Tones: enabled when tone **or** swept sine calibration data exists **and** an adapter is attached — verification is a live measurement. The condition is deliberately not tone-only: with Tone Lookup From Swept Sine checked, the sweep is the table a `Tone` stimulus is scaled by, so it is the one that has to be verified.
3. Test Clicks: enabled when click calibration data exists **and** an adapter is attached. Only `calibrate_clicks` ever writes that table, so unlike Test Tones there is no alternative source to account for.
4. Design Filter: enabled when tone **or** swept sine calibration data exists — no adapter needed, since the design sample rate can be entered in the dialog. `Engine.design_filter` prefers the tone LUT and falls back to swept sine.
5. Test Filter: enabled when a filter has been designed or loaded **and** an adapter is attached — verification is a live measurement.
6. Copy Filter Coefficients: enabled when a filter has been designed or loaded — no adapter needed, since it only reads taps that already exist.
7. Tone Lookup From Swept Sine: always enabled — it is a lookup preference on committed data, meaningful with or without an adapter.
8. Reset Calibration: always enabled (except while a calibration run is in progress) — it only clears acquired data, not the adapter or settings.

## Closing, Loading And Unsaved Results

The window tracks whether its calibration has results that have not been
saved: any action that changes `Engine.CalibrationData` (a sweep, a test, a
refinement, a filter design, a background capture — counted by
`Engine.DataRevision`) or re-measures the reference, on an engine that has
tables to save, marks it unsaved; Save .esgc and Load .esgc clear the mark, as
does Reset Calibration (nothing is left to save). Closing the window or loading
another calibration (Load .esgc, or an entry under Recent Calibrations) over
unsaved results asks first: **Save** (the action goes ahead only if the file
was written), **Discard**, or **Cancel**.

Closing while a run is in progress does not tear the window down underneath
it. The close calls `Engine.cancel()` — the same request Stop makes — and the
status line says the window will close when the run has stopped; the sweep
aborts at its next measurement, atomically as always, and the window then
closes through the normal path (so unsaved results from earlier runs are
still offered a save). A run that does not poll for cancellation (Save, Load,
Design Filter) finishes first. While one action is running, a second one
arriving from a menu is refused with a status message rather than started
inside it. If the figure is deleted outright (`close all force`), the engine
is still told to stop.


Save, Design Filter, Test Filter and Print Summary push the Reference, Mic Sensitivity and
Normative fields to the engine first, as every run does, so the file and the summary match
the screen. Notes typed after a save count as unsaved work and are offered a save on close.

## Runtime Ownership And Independence

CalibrationGui holds no runtime or protocol state of its own. It keeps a single `Host` reference (a `stimgen.HardwareHost`, or empty when offline) and asks the host for everything hardware-related. All runtime and protocol objects live on the host side.

This is what keeps stimgen independent of any experiment framework, and it means CalibrationGui does not require a StimPlayer runtime handoff to function.

## Error Surfaces You Should Expect

Raised by the GUI itself:

1. `stimgen:calibration:CalibrationGui:noHost` — a runtime menu action was used with no host attached.

Raised by the host (identifiers are host-specific; the ones below are representative):

2. `<host>:noRuntimeInterfaces` — no interfaces available on the loaded protocol.
3. `<host>:attachAdapterFailed` — no interface could build a working `HwAdapter`.
4. `<host>:missingParameter` — a required buffer/trigger parameter was not found.
5. `<host>:noSampleRate` — no interface reported a usable sample rate.
6. `<host>:connectFailed` — the interface failed to connect.

These are surfaced in the status label and a uialert dialog.

## Minimal Compatibility Test

Use this quick test after protocol changes:

```matlab
gui = stimgen.calibration.CalibrationGui(stimgen.calibration.Engine(), host);
% In GUI: File > Initialize Runtime From Protocol... and select protocol
% Expect: status shows adapter attached, calibration buttons enabled
```

If buttons remain disabled, the selected protocol does not satisfy interface/tag/sample-rate requirements above.

## Maintenance Notes

When editing protocol hardware circuits for calibration support:

1. Keep required parameter names stable.
2. Ensure module Fs is configured and non-zero.
3. Verify connectability before launching CalibrationGui.
4. Re-run the minimal compatibility test.

## See Also

1. [stimgen_calibration.md](stimgen_calibration.md)
2. [stimgen_StimCalibration.md](stimgen_StimCalibration.md)
3. +stimgen/+calibration/Engine.m
