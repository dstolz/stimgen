# Continuous stimuli

Every other stimulus in `stimgen` is one-shot: a finite, gated waveform that is triggered, plays, and
ends. The continuous classes are the exception. They produce a *seamlessly loopable block* and own
their own playback — call `start()` and the sound runs until `stop()`.

This guide covers `stimgen.ContinuousTone`, `stimgen.ContinuousNoise`, and the two pieces behind
them. It is both a user guide and a developer reference. Start at
[stimgen_overview.md](stimgen_overview.md) for the package as a whole.

Source classes:

- [+stimgen/ContinuousTone.m](../+stimgen/ContinuousTone.m)
- [+stimgen/ContinuousNoise.m](../+stimgen/ContinuousNoise.m)
- [+stimgen/+continuous/Playable.m](../+stimgen/+continuous/Playable.m) — the mixin
- [+stimgen/+continuous/Stream.m](../+stimgen/+continuous/Stream.m) — the streaming engine

## What These Classes Provide

- **Gapless, indefinite playback** through the sound card, driven by the stimulus object itself.
- **Click-free parameter changes.** Editing `Frequency` (or any other parameter) while running
  crossfades to the new waveform instead of restarting it. The exception is `Fs`: an open
  audio device keeps the rate it was opened at, so a change of sample rate fades out, reopens
  the device at the new rate and fades in again. If the device will not open at that rate
  the stream stays stopped and the log says why.
- **Envelope modulation by another `StimType`.** Any stimulus object can act as the modulator; its
  waveform becomes a gain applied to the carrier, either looping continuously or fired one shot at a
  time.

## Quick Start

```matlab
t = stimgen.ContinuousTone;
t.Fs = 48000;          % must be a sound-card rate, see Sample Rate below
t.Frequency = 1000;
t.start;               % sounds indefinitely, fading in over RampDuration
t.Frequency = 2000;    % crossfades; no click
t.stop;                % fades out and releases the device
```

Continuous AM noise, modulated by the envelope of an `AM` object:

```matlab
n = stimgen.ContinuousNoise;
n.Fs = 48000; n.HighPass = 2000; n.LowPass = 8000;

n.EnvelopeSourceClass = "AM";            % builds a live stimgen.AM
n.EnvelopeSource.AMRate = 4;             % edit the modulator like any stimulus
n.EnvelopeMode  = "Loop";
n.EnvelopeDepth = 1;

n.start; pause(5); n.stop
```

## The Architecture

Continuous and discrete stimuli differ in *lifecycle*, not synthesis — `sin(2*pi*f*t)` is the same
either way. So the continuous behavior is a mixin layered onto the existing carrier classes:

```
stimgen.Tone  ──┐
                ├── stimgen.ContinuousTone
stimgen.        │
  continuous.   ┤
  Playable    ──┤
                ├── stimgen.ContinuousNoise
stimgen.Noise ──┘
```

`ContinuousTone` therefore inherits `CalibrationType = "tone"` and `Frequency` from `stimgen.Tone`,
so calibration works unchanged; `ContinuousNoise` inherits `"filter"` from `stimgen.Noise`. Both are
discovered automatically by `stimgen.StimType.list()` and appear in the `StimPlayer` type dropdown,
plot, and serialize like any other stimulus.

`Playable` holds the engine by **composition**, so `stimgen.continuous.Stream` is testable on its own
and knows nothing about stimuli:

```matlab
s = stimgen.continuous.Stream;
s.set_carrier(sin(2*pi*1000*(0:47999)/48000), 48000);
s.start; pause(3); s.stop
```

## Duration Is The Loop-Block Length

This is the single most important difference from the discrete classes. `Duration` does not set how
long the stimulus lasts — playback is indefinite. It sets the length of the block that is looped, and
that has two consequences:

- **Frequency resolution.** `ContinuousTone` snaps `Frequency` to the nearest whole number of cycles
  per block so the block joins to itself with no phase step. The error is bounded by `Fs/(2*N)`:
  ±0.5 Hz for a 1 s block at 48 kHz, ±2 Hz for a 250 ms block. The value actually synthesized is
  reported by `RealizedFrequency`, and any deviation is logged at `vprintf` level 2.
- **Narrow noise bands need long blocks.** `ContinuousNoise` bins are spaced `Fs/N` apart. A band
  narrower than one bin raises `stimgen:ContinuousNoise:EmptyBand`; increase `Duration`.

The default `Duration` is 1 s for both classes, which is a good balance.

## No Gating — Use RampDuration

Neither class ever gates its block: `update_signal` does not call `apply_gate`, `ApplyWindow`
defaults to `false`, and `ApplyWindow`, `WindowDuration`, `WindowFcn` and `WindowMethod` are removed
from the GUI. A cosine ramp *inside* a looping block would fire once per lap, which is exactly the
artifact these classes exist to avoid.

A few other inherited properties are unused for the same kind of reason and are also left out of the
GUI and of `UserProperties`: `Tone`'s `Polarity` (alternation is across presentations, and there are
none), `Noise`'s `TransitionWidth`, `StopbandAttenuation` and `FilterOrder` (there is no FIR — the
band edges are exact to one bin), and every `Background*` property (a continuous stimulus is itself
the ongoing sound). `OnsetPhase` on `ContinuousTone` is in degrees, as on `Tone`.

Fading is instead applied to the **stream**: `RampDuration` (default 20 ms) fades in on `start()` and
out on `stop()`. `CrossfadeDuration` on the `Stream` (also 20 ms) governs the equal-power crossfade
used when a parameter changes mid-playback.

## How Seamlessness Is Achieved

**`ContinuousTone`** snaps to integer cycles per block, as described above.

**`ContinuousNoise`** synthesizes in the **frequency domain** rather than using the `randn` + `filter`
path of `stimgen.Noise`. That matters: a time-domain FIR has a startup transient and leaves the block
edges mismatched, so the loop would tick once per lap. An inverse FFT of a band-limited random-phase
spectrum is periodic by construction, so it does not.

For the same reason `ContinuousNoise` sets the protected `suppressCalFilter_` flag and folds the
calibration filter into the spectrum as a **magnitude response** instead of letting
`stimgen.StimType/apply_calibration` filter in the time domain. Only the magnitude is used: phase
would merely delay a loop of random-phase noise, and omitting it removes any group-delay compensation
to get wrong. An equalizer designed for another sample rate is refused, as it is everywhere else
(`stimgen.util.assert_filter_rate`): at the wrong rate it would correct the wrong frequencies. Since a
calibration is usually measured at the hardware rate, that means a calibrated `ContinuousNoise` on a
48 kHz sound card needs `ApplyCalibration` off or a calibration made at that rate.

The random phases are drawn from `Noise`'s `RandomStream` when one is set, so the same loop can be
generated again without touching the global random stream.

## Envelope Modulation

| Property | Meaning |
|---|---|
| `EnvelopeSourceClass` | Class name of the modulating stimulus, or `"None"`. Setting it builds a live instance at the carrier's `Fs`, with `ApplyCalibration` off. |
| `EnvelopeSource` | The live modulator object. Edit it like any stimulus; changes reach a running stream immediately. |
| `EnvelopeMode` | `"Off"`, `"Loop"`, or `"OneShot"`. |
| `EnvelopeMethod` | `"Direct"` (default), `"Hilbert"`, or `"RectifyLowpass"`. |
| `EnvelopeLowpass` | Cutoff for `RectifyLowpass` only, Hz. |
| `EnvelopeDepth` | `[0 1]`. Applied gain is `1 - depth + depth*envelope`, matching `stimgen.AMnoise`. |

**Extraction methods.** `Direct` clamps negatives to zero and normalizes — correct for the objects
worth using as modulators (`AM`, `AttackModNoise` with `EnvelopeOnly`, `ClickTrain`), which already
*are* envelopes. (`stimgen.AM` is the sinusoidal modulator of `AMnoise` with no carrier; `AMnoise`
itself no longer has an `EnvelopeOnly` switch.) `Hilbert` takes `abs(hilbert(x))`, which works on any waveform including a raw tone.
`RectifyLowpass` rectifies and zero-phase low-passes, preserving time alignment.

**Timing.** In `"Loop"` mode the envelope wraps on its **own read pointer**, independent of the
carrier's. The envelope period therefore does not have to divide the carrier block length, and either
can be changed without disturbing the other. In `"OneShot"` mode the carrier runs unmodulated until
`trigger_envelope()` is called, which plays the envelope once and returns the gain to unity.


A change of envelope source, mode or depth on a running stream is crossfaded over
`CrossfadeDuration`, like a carrier change: the gain the old envelope would have applied is
blended into the new one's.

A new envelope source is built with `ApplyWindow` off. Its gate would be part of the envelope,
and looped, the gain would dip to zero once per lap. It can be turned back on in **Edit
Source**; a gated source in `"Loop"` mode, and a looping envelope whose end does not meet its
beginning (a modulator whose `Duration` is not a whole number of its periods), are each
logged once.

## Sample Rate

Set `Fs` to a native sound-card rate: **44100, 48000, 88200, 96000, 176400 or 192000 Hz.** Both
constructors default to 48000 rather than inheriting the `stimgen` default of 97656.25 Hz, which is a
TDT rate.

Windows shared-mode audio will *accept* almost any rate and silently resample, so a non-native rate
does not fail — but the resampler destroys the sample-exact loop seam these classes work to produce.
`Stream.open_device_` detects this and warns at `vprintf` level 0. A device that genuinely cannot
open raises `stimgen:continuous:Stream:UnsupportedSampleRate`.

## Use In StimPlayer

Continuous classes appear in the type dropdown and can be added to a bank. Within `StimPlayer`:

- The parameter panel gains a **Start/Stop** button and an **Edit Source…** button that opens the
  modulator's own parameter window. Both are ordinary `propMeta` `button` rows (`callback`
  `'toggle'` and `'edit_envelope_source'`).
- The **Play** button toggles the stream rather than doing a blocking preview, and reads **Stop**
  while the selected item is streaming.
- A Run **skips** continuous items — they are not trials. `select_next_idx` never picks one,
  `update_buffer` never writes one to a hardware buffer, and their repetitions are not counted in
  the run's total, so a bank that mixes the two kinds still completes. The check before a Run says
  so when the bank holds any.
- `StimPlayer` sets every bank item to its own `Fs`. With a TDT rate there, a continuous item will
  not open the sound card (see [Sample Rate](#sample-rate)); set the player's `Fs` to a sound-card
  rate to use one from the bank.

## Relation To The Other Ongoing-Sound Features

There are three, they solve different problems, and they share no code:

| Feature | Who plays it | Use it for |
|---|---|---|
| `ContinuousTone` / `ContinuousNoise` (this page) | the stimulus object, through the computer's sound card | a sustained sound you start and stop by hand, edit live, or modulate by another stimulus's envelope |
| `stimgen.stream` (`StreamEngine`, block generators) | an engine feeding a write-ahead output | long, uninterrupted hardware playback generated block by block; no sound-card output class exists yet |
| `Background*` properties ([stimgen_Background.md](stimgen_Background.md)) | a presenter (the host application) | a calibrated sound that runs under the stimuli of a session |

A `Continuous*` object cannot be opened as a block generator (`open_block_generator` accepts only a
plain `Tone` or `Noise`) and takes no background.

## Caveats

- **Sound-card output is not SPL-calibrated.** `apply_calibration` still scales the block to the LUT
  voltage, but `Stream.set_carrier` peak-normalizes before writing to the device (as
  [@StimType/play.m](../+stimgen/@StimType/play.m) does), so sound-card level is relative.
- **Hardware (TDT) continuous output is not supported.** The `HardwareHost` buffer/trigger contract
  is strictly one-shot and zero-pads both ends of the buffer. Continuous output there would need a
  new parameter contract and an RPvds circuit change.
- **`Stream` is not reentrant** and guards itself accordingly. `audioDeviceWriter` blocks when its
  queue is full, and a blocked write lets MATLAB's event queue dispatch the timer callback; without
  the `inFrame_` guard that corrupts the read pointers or releases the device mid-`step`. Preserve
  that guard, and keep `halt_()` retiring the timer *before* the device.
- **`copy()` detaches the stream.** A copied object gets its own (stopped) engine and its own
  modulator instance, so deleting one never silences the other.
- **The modulator's parameters are not saved.** `EnvelopeSourceClass` and the envelope settings
  round-trip through `toStruct`/`fromStruct` and a `.spl` bank; the edits made to the live
  `EnvelopeSource` object do not, so a restored stimulus has a default modulator of that class.
- **Several streams can run at once** (a tone and a noise, say), each on its own device handle and
  timer. Starting one clears only *stale* stream timers — those whose owning `Stream` no longer
  exists, left by a session that ended badly.
- **Not covered by the automated tests where it needs the device.** `tests/ContinuousTest.m` checks
  the loop blocks, the settings and the bank behaviour; nothing in the suite opens the sound card,
  so `start()`/`stop()` and the crossfade are verified by ear.

## Related Documentation

- [stimgen_overview.md](stimgen_overview.md)
- [stimgen_StimType.md](stimgen_StimType.md)
- [stimgen_StimPlayer.md](stimgen_StimPlayer.md)
- [stimgen_calibration.md](stimgen_calibration.md)
