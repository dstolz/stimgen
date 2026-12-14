# stimgen

MATLAB toolbox for auditory stimulus generation, playback, and speaker/microphone
calibration.

`stimgen` builds precisely parameterized acoustic stimuli (tones, noise, AM/FM,
swept sines, click trains, TORCs, dynamic moving ripples, recorded sound files), manages banks of them for playback, and converts
requested sound levels into hardware voltages via a measured calibration.

`stimgen` runs standalone, with no dependency on any host application — any host
application can drive it through the two abstract interfaces described below.

> ## 📖 [Documentation Wiki](https://github.com/dstolz/stimgen/wiki)
>
> Full documentation lives in the **[project wiki](https://github.com/dstolz/stimgen/wiki)**, organized in two branches:
>
> - **[User Guide](https://github.com/dstolz/stimgen/wiki/Getting-Started)** — for experimenters working through the GUIs, including a complete **[walkthrough tutorial](https://github.com/dstolz/stimgen/wiki/Tutorial-Your-First-Stimulus-Session)**
> - **[Developer Guide](https://github.com/dstolz/stimgen/wiki/Developer-Guide)** — architecture, extension points, and integration for backend developers

## Requirements

- MATLAB R2021a or newer
- Signal Processing Toolbox (required)
- Audio Toolbox (only for sound-card playback/preview)

## Installation

Clone the repository and add its **root** to the MATLAB path — not the `+stimgen`
folder itself, which MATLAB resolves as a package:

```matlab
addpath('C:\src\stimgen')
```

Verify:

```matlab
t = stimgen.Tone;
t.Frequency = 4000;
t.plot
```

## Quick start

```matlab
% Build a stimulus
t = stimgen.Tone;
t.Frequency = [1000 2000 4000];   % vectorized properties expand into variants
t.SoundLevel = 65;
t.Duration = 0.2;
t.play

% Stimulus bank editor and player (offline: speaker preview only)
stimgen.StimPlayer

% Calibration GUI (offline: inspect or load a saved .esgc calibration)
stimgen.calibration.CalibrationGui
```

## Stimulus types

| Class | Description |
|---|---|
| `stimgen.Tone` | Pure tone |
| `stimgen.Noise` | Band-limited noise |
| `stimgen.AMnoise` | Amplitude-modulated noise |
| `stimgen.AttackModNoise` | Noise with modulated attack |
| `stimgen.FMtone` | Frequency-modulated tone |
| `stimgen.SweptSine` | Swept sine (chirp) |
| `stimgen.ClickTrain` | Click train |
| `stimgen.TORC` | Temporally orthogonal ripple combination (Klein et al. 2000) |
| `stimgen.DMR` | Dynamic moving ripple and ripple noise (Escabí & Schreiner 2002) |
| `stimgen.SoundFile` | Playback of a catalog of sound files (vocalizations, natural sounds), one variant per file |
| `stimgen.Patch` | A signal graph built from reusable components (oscillator, noise, pulse train, mixer, ...), edited in `stimgen.PatchEditor` |
| `stimgen.AM` | Sinusoidal amplitude-modulation envelope with no carrier |
| `stimgen.ContinuousTone` | Continuously playing tone (gapless, self-driven) |
| `stimgen.ContinuousNoise` | Continuously playing band-limited noise |

All derive from `stimgen.StimType`, which handles gating, normalization,
calibration, and variant expansion. To add a stimulus type, subclass
`stimgen.StimType` and implement `update_signal`. See
[`documentation/stimgen_StimTypes.md`](documentation/stimgen_StimTypes.md),
[`documentation/stimgen_SoundFile.md`](documentation/stimgen_SoundFile.md) and
[`documentation/stimgen_Patch.md`](documentation/stimgen_Patch.md).

The two `Continuous*` classes additionally mix in `stimgen.continuous.Playable`.
Rather than producing a finite gated burst, they loop a seamless block and own
their own sound-card playback (`start()`/`stop()`), and can be amplitude-modulated
by the envelope of any other stimulus object. See
[documentation/stimgen_continuous.md](documentation/stimgen_continuous.md).

## Calibration

The calibration subsystem separates measurement math from hardware I/O:

- `stimgen.calibration.Engine` — reference measurement, tone/click/swept-sine
  calibration, equalization filter design, `.esgc` save/load. Depends only on the
  abstract adapter below, never on hardware directly.
- `stimgen.calibration.HwAdapter` — abstract; implement `sample_rate()` and
  `play_and_record(signal)` to support a new device. `record(nSamples)` is
  concrete (silent `play_and_record` by default) and is what the reference
  measurement uses.
- `stimgen.calibration.WindowsSoundCardAdapter` — built-in adapter using the
  system sound card.

```matlab
adapter = stimgen.calibration.WindowsSoundCardAdapter();
eng = stimgen.calibration.Engine(adapter);
eng.ReferenceFrequency = 1000;
eng.calibrate_reference();
eng.calibrate_tones();
eng.save('my_cal.esgc');
```

## Integrating with a host application

Two abstract classes are the only integration points; implement them to drive
`stimgen` from your own experiment framework:

- **`stimgen.HardwareHost`** — protocol loading, connect/release, device mode,
  and parameter lookup for `stimgen.StimPlayer` and
  `stimgen.calibration.CalibrationGui`. Pass an instance to their constructors;
  omit it to stay in offline preview mode.
- **`stimgen.calibration.HwAdapter`** — play/record for `Engine`.

`stimgen` never references host types directly, which is what keeps this package
independent.

## Logging

`stimgen.util.vprintf(level, ...)` is gated by the global `GVerbosity`
(`-1` log only, `0` critical, `1` info, `2` debug, `3` verbose, `4` trace). By
default it prints to the command window and writes a daily log under
`fullfile(tempdir,'stimgen_error_logs')`.

A host application with its own logger can take delivery of every message
instead, by implementing `stimgen.LogSink` and installing it:

```matlab
stimgen.util.logSink(myapp.LogBridge());   % forward everything to the host
stimgen.util.logSink([]);                  % back to the built-in logger
```

While a sink is installed, `stimgen` writes nothing of its own. See
[`documentation/stimgen_logging.md`](documentation/stimgen_logging.md).

## Documentation

Start with the **[wiki](https://github.com/dstolz/stimgen/wiki)** — a
[User Guide with a walkthrough tutorial](https://github.com/dstolz/stimgen/wiki/Tutorial-Your-First-Stimulus-Session)
for GUI users and a [Developer Guide](https://github.com/dstolz/stimgen/wiki/Developer-Guide)
for backend developers.

For per-class deep dives, see [`documentation/`](documentation/), including
`stimgen_overview.md`, `stimgen_StimType.md`, `stimgen_StimPlayer.md`,
`stimgen_calibration.md`, and `stimgen_logging.md`.

## License

GNU GPL v3.0 — see [LICENSE](LICENSE).

Daniel Stolzberg, PhD — daniel.stolzberg@gmail.com
