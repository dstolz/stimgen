# Stimulus Generation Package

`stimgen` is a standalone stimulus authoring, calibration, and playback toolbox with no dependency on any host application; host applications integrate through the abstract `stimgen.HardwareHost` and `stimgen.calibration.HwAdapter` classes.

At a high level, the package lets you:

- define waveforms as MATLAB objects (tones, noise, clicks, and more)
- scale those waveforms with acoustic calibration data so requested dB SPL levels are accurate
- present them through MATLAB preview audio or hardware playback

This overview is the entry point for the subsystem. The first half is for users operating the tools; the developer notes at the end are for people extending the package.

## Documentation map

- [stimgen_StimType.md](stimgen_StimType.md): base stimulus contract and extension points (developer reference)
- [stimgen_StimTypes.md](stimgen_StimTypes.md): catalog of built-in stimulus classes and their properties
- [stimgen_Patch.md](stimgen_Patch.md): stimuli built by wiring reusable components together, where one component drives another's parameter (AM, FM, pulsed, mixed)
- [stimgen_PatchEditor.md](stimgen_PatchEditor.md): drag-and-drop editor for a patch signal graph
- [stimgen_StimPlay.md](stimgen_StimPlay.md): repetition and selection wrapper used by playback tools (developer reference)
- [stimgen_SoundFile.md](stimgen_SoundFile.md): playback of pregenerated sound files, including calibration of spectrotemporally complex material
- [stimgen_Background.md](stimgen_Background.md): embedding a stimulus in an ongoing background — a tone in noise, or AM, a gap or FM as a change made to the background itself
- [stimgen_StimPlayer.md](stimgen_StimPlayer.md): standalone stimulus-bank tool with `.spl` save/load support
- [stimgen_StimInspector.md](stimgen_StimInspector.md): detail window for one stimulus — waveform, spectrum, spectrogram, THD and signal metrics; a microphone recording is shown in Pa and dB SPL, with sound-level-meter readouts and band levels
- [stimgen_CombinationViewer.md](stimgen_CombinationViewer.md): every variant combination of one stimulus side by side — tiles, overlay or stack, waveform or spectrum — generated on copies so the bank is not moved
- [stimgen_SpotCheck.md](stimgen_SpotCheck.md): play one stimulus through the rig, record it, and compare what came back with what was asked for
- [stimgen_continuous.md](stimgen_continuous.md): continuously playing stimuli, gapless streaming, and envelope modulation
- [stimgen_calibration.md](stimgen_calibration.md): calibration concepts, GUI walkthrough, and programmatic workflow
- [stimgen_CalibrationGui.md](stimgen_CalibrationGui.md): calibration GUI reference
- [stimgen_SweptSineCalibration.md](stimgen_SweptSineCalibration.md): swept-sine calibration method
- [stimgen_FilterShaper.md](stimgen_FilterShaper.md): optional iterative equalizer that fits the output filter until the measured response follows a low-pass, high-pass or band-pass shape
- [stimgen_StimCalibration.md](stimgen_StimCalibration.md): the headless `StimCalibration` wrapper stimulus objects hold
- [stimgen_TDT_RPvds.md](stimgen_TDT_RPvds.md): TDT/RPvds hardware circuit contract and legacy file types

## Core workflow

Most `stimgen` workflows follow the same model:

1. Create or edit a `stimgen.StimType` object such as `Tone` or `Noise`.
2. Wrap it in `stimgen.StimPlay` if you need repetitions, ISI handling, or ordered/shuffled presentation.
3. Attach calibration when output level must be tied to measured SPL.
4. Present the result through `stimgen.StimPlayer` or your experiment's hardware circuit.

Minimal example:

```matlab
tone = stimgen.Tone;
tone.Frequency = 4000;
tone.SoundLevel = 60;
tone.update_signal;
tone.play          % preview through the computer speakers

sp = stimgen.StimPlay(tone);
sp.Reps = 20;
sp.ISI = [0.8 1.2];
```

## Built-in stimulus classes

- `stimgen.Tone` — pure tone; `Frequency` and `OnsetPhase` may be vectorized to define variants
- `stimgen.Noise` — band-limited Gaussian noise
- `stimgen.AM` — sinusoidal amplitude-modulation envelope, carrier-free (the modulator of `AMnoise` on its own)
- `stimgen.AMnoise` — sinusoidally amplitude-modulated noise
- `stimgen.AttackModNoise` — attack-shaped modulated noise
- `stimgen.ClickTrain` — periodic click train
- `stimgen.FMtone` — frequency-modulated tone
- `stimgen.SweptSine` — logarithmic chirp (also used by calibration)
- `stimgen.TORC` — temporally orthogonal ripple combination, for STRF estimation by spectrotemporal reverse correlation
- `stimgen.DMR` — dynamic moving ripple and ripple noise (Escabí & Schreiner 2002), seeded segments whose envelope is reconstructable per trial
- `stimgen.SoundFile` — playback of pregenerated sound files (vocalizations, phonemes); see [stimgen_SoundFile.md](stimgen_SoundFile.md)
- `stimgen.Patch` — a stimulus whose signal chain is a graph you build from reusable components, where a component's output drives another component's *parameter*; one mechanism covers AM, FM, pulsed and mixed stimuli. See [stimgen_Patch.md](stimgen_Patch.md)
- `stimgen.ContinuousTone` — continuously playing tone; self-driven, gapless
- `stimgen.ContinuousNoise` — continuously playing band-limited noise; self-driven, gapless
- `stimgen.BackgroundAM`, `stimgen.BackgroundGap`, `stimgen.BackgroundFM` — a change made to an ongoing background (amplitude modulation, a gap, frequency modulation of a steady tone) rather than a sound of its own

Any of the classes above the last line, other than the two continuous ones, can also be embedded *in* an ongoing background (a tone in noise) through its `Background` properties. stimgen defines and calibrates the background; a presenter that owns the audio stream plays it continuously. See [stimgen_Background.md](stimgen_Background.md).

See [stimgen_StimTypes.md](stimgen_StimTypes.md) for the full property reference of each class.

Each class above other than `Patch` is a fixed recipe. Reach for `stimgen.Patch` when a stimulus needs a *combination* of features — a modulator feeding a carrier's amplitude or frequency, a pulse train gating a tone, several sources summed — rather than writing another class.

The two continuous classes behave differently from the rest: they loop a seamless block and own their
own sound-card playback (`start()`/`stop()`) rather than being triggered as finite one-shot bursts, they can
be amplitude-modulated by the envelope of any other stimulus object, and they take no `Background`. See
[stimgen_continuous.md](stimgen_continuous.md).

To present a family of related stimuli (e.g., a frequency × level grid), assign vector values to the relevant properties and use the variant-selection controls on `stimgen.StimType` (`VariantSelectionMode`, `VariantCombinationMode`, and related methods). This replaced the older `multiTone` class, which has been removed.

## Choosing the right tool

### Use the calibration GUI (`stimgen.calibration.CalibrationGui`) when

- you need measured SPL-to-voltage mapping for a speaker or earphone
- you want to save or load reusable `.esgc` calibration files
- your stimulus classes will run with `ApplyCalibration = true`

See [stimgen_calibration.md](stimgen_calibration.md) for the full walkthrough.

### Use `StimPlayer` when

- you want a stimulus bank editor and player, with or without hardware
- you want easy local speaker preview even when hardware is absent
- you want to save and reload stimulus banks as `.spl` files
- you want to hear what the rig makes of the stimulus you are editing: **Capture Selected Stimulus** plays it through hardware that records (`CaptureAdapter`, or the host's calibration adapter), and opens the microphone record in an inspector that reads it in dB SPL

`stimgen.StimPlayer` optionally accepts a `stimgen.HardwareHost` that provides the hardware interfaces used for playback; omit it for speaker-preview-only operation. The older `StimGenInterface` and `StimGenInterface_Simple` GUIs have been removed; `StimPlayer` is the current playback tool.

### Use `SpotCheck` when

- you have a calibration already and want to confirm that *this* stimulus comes out of the speaker at the level it asks for
- you want to see what the rig did to a waveform — rolloff, distortion, a clipped input stage — before a session rather than after it
- you want a saved record of that check, with both waveforms and every metric

`stimgen.SpotCheck` plays one stimulus through the calibration engine's adapter, records the microphone, and hands the result to `stimgen.StimInspector`. It answers a question a calibration cannot: a calibration maps table points, a spot check measures a whole waveform. See [stimgen_SpotCheck.md](stimgen_SpotCheck.md).

StimPlayer's capture measures the same way — the same acquisition, the same "measured as it was calibrated" rule, the same recording class — without leaving the bank editor. Reach for SpotCheck when you want the side-by-side comparison plots and a saved result file; reach for the capture when you are tuning a bank and want to see what came back.

## Runtime and hardware expectations

Hardware playback requires the host to expose a specific set of RPvds circuit parameters; if the
protocol is missing or those parameters are unavailable, the GUIs still open, but only speaker
preview is available. See [stimgen_TDT_RPvds.md](stimgen_TDT_RPvds.md) for the exact parameter
contract and TDT-specific legacy file types.

## Saved file types

- `.esgc`: calibration files from the `stimgen.calibration` package (legacy `.sgc` files are not supported: `Engine.load` rejects any other extension with `stimgen:calibration:Engine:wrongFormat`, so an old calibration has to be re-measured)
- `.spl`: stimulus-bank files from `StimPlayer`
- `.eprot`: host protocol files, which a host can load to reach hardware (via `HardwareHost.loadProtocol`); see [stimgen_TDT_RPvds.md](stimgen_TDT_RPvds.md)

## Developer notes

Several package behaviors are driven by file and metadata conventions:

- `stimgen.StimType.list()` scans `+stimgen` to decide which classes appear in GUI lists.
- `propMeta()` and `create_gui()` control how stimulus editors are built; a new subclass with clean metadata usually appears in `StimPlayer` without any player changes.
- `StimType.apply_calibration()` and the calibration engine are coupled through the stimulus class's `CalibrationType` constant.
- Every tooltip in the package lives in `+stimgen/tooltips.json`, one section per class, and is read through `stimgen.util.tooltip()`. See [Hover help](stimgen_StimType.md#hover-help).

Practical implications:

- Adding a new stimulus class is usually straightforward: implement `update_signal()`, define user-facing properties with good `propMeta()` metadata, and keep the constructor callable with no required arguments. See [stimgen_StimType.md](stimgen_StimType.md).
- Adding a new calibration mode requires coordinated edits across the `stimgen.calibration` package and `StimType`.

## Related files

- [+stimgen/@StimType/StimType.m](../../+stimgen/@StimType/StimType.m)
- [+stimgen/StimPlay.m](../../+stimgen/StimPlay.m)
- [+stimgen/@StimPlayer/StimPlayer.m](../../+stimgen/@StimPlayer/StimPlayer.m)
- [+stimgen/@StimCalibration/StimCalibration.m](../../+stimgen/@StimCalibration/StimCalibration.m)
- [+stimgen/+calibration/](../../+stimgen/+calibration/)
