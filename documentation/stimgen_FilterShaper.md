# stimgen.calibration.FilterShaper

An optional, iterative, automatic equalizer whose target is a low-pass, high-pass or band-pass shape
rather than flat. You state the shape; the tool measures the speaker, designs an FIR, measures the
speaker through it, and corrects the FIR until the measured response follows the shape within a
tolerance, under limits that protect the speaker.

It is separate from the equalizer `Engine.design_filter` makes. That one is designed open loop from a
lookup table and is what stimuli are calibrated through; it is never modified here.

| Piece | Role |
| --- | --- |
| `stimgen.calibration.TargetShape` | the target: `lowpass(fc, slope)`, `highpass(fc, slope)`, `bandpass([f1 f2], slope)` |
| `Engine.fit_shaped_filter(target, ...)` | the measurement loop, the limits, and the stored record |
| `Engine.apply_shaped_filter(x, fs)` | run a waveform through the fitted filter |
| `stimgen.calibration.FilterShaper` | the window (and a headless wrapper) |

## Opening it

From the calibration app: **Tools > Filter Shaper...**, or the toolbar button. It opens on the
calibration window's engine and hardware, and its runs go through that window's busy state: the
calibration controls lock, the calibration window's Stop aborts the fit, and a fit marks the calibration unsaved.

Standalone:

```matlab
a  = stimgen.calibration.WindowsSoundCardAdapter(SampleRate=48000);
fs = stimgen.calibration.FilterShaper(a);          % or an Engine, or a HardwareHost
```

Any hardware is supported: the engine reaches the rig only through `stimgen.calibration.HwAdapter`.
With no adapter the window opens offline; a target can be set up and a fit stored in a loaded
calibration inspected, and Measure and Fit are disabled.

## The target

`TargetShape` uses the Butterworth magnitude, so a corner is the -3 dB point and each skirt settles to
the stated slope in dB per octave (it need not be a multiple of 6: this is a magnitude to fit, not a
filter to realize). `FloorDb` (default -60) bounds it below. The shape is relative: only its form is
fitted, and stimulus level remains the lookup tables' business.

In the window, **Low corner** is the high-pass corner or the low edge of a band-pass; **High corner**
is the low-pass corner or the high edge of a band-pass.

## What a fit does

1. Plays a log-sine chirp at the probe voltage and measures the speaker's response.
2. Required filter gain = target - measured response, clamped to the limits, fitted as a linear-phase
   FIR (`Engine.arbmag_fir_`, shared with `design_filter`) and referenced to 0 dB at its largest gain.
3. Plays the chirp through the FIR and measures again. Both responses are deconvolved against the raw
   chirp, so the second is the filter+speaker chain.
4. Removes the one level offset that best aligns measured and target, feeds the remaining error back
   (`StepFraction`, bounded by `MaxStepDb`), and redesigns.

It stops when the worst error is within `ToleranceDb` (`converged`), after `MaxIterations`
(`maxIterations`), when the limits leave nothing to change (`limited`), or when you stop it
(`stoppedEarly`). The best iteration is kept.

**Stopping early.** If the match on screen is already good enough, **Stop** (`FilterShaper.stop`,
`Engine.finish_early`) ends the loop: the measurement in progress completes, no further filter is
designed, and the best iteration so far is stored like any other fit. Pressed before any filter has
been measured, the run ends with the speaker's response and stores nothing. **Abort**
(`FilterShaper.abort`, `Engine.cancel`) is the other way out: it discards the run and leaves the
calibration as it was.
A fit that does not reach tolerance is still stored, with `passed = false`.

**How the error is judged.** Within `JudgeDepthDb` (default 40 dB) of the passband the measured shape
must be within +/-`ToleranceDb` of the target. Deeper than that the measurement is limited by the noise
floor and the speaker's distortion products, so the response only has to stay below `-JudgeDepthDb`
(+`ToleranceDb`).

## Fit settings

| Option | Default | Meaning |
| --- | --- | --- |
| `NumCoefficients` | 513 | filter length in taps (forced odd) |
| `MaxCoefficients` | 0 (off) | a positive N searches for the fewest taps, up to N, that pass; see [Fewest taps](#fewest-taps) |
| `MinCoefficients` | 33 | shortest length that search tries |
| `Store` | true | false returns the result without storing it in the calibration |
| `FrequencyRange` | `[max(100, 2*Fs/taps), 0.9*Nyquist]` | band measured and fitted, Hz |
| `ToleranceDb` | 2 | pass criterion |
| `JudgeDepthDb` | 40 | depth to which the shape is judged two-sided |
| `MaxIterations` | 6 | filters to try; 0 measures the speaker only and stores nothing |
| `StepFraction` | 0.7 | fraction of the error corrected per iteration |
| `SmoothingOctaves` | 1/6 | smoothing of the measured response and error before inversion |
| `Duration`, `TailDuration`, `RepeatCount`, `NumPoints` | 1 s, 0.5 s, 2, 120 | the chirp and the measurement grid |
| `DesignMethod` | `"freqsamp"` | or `"ls"`; see `design_filter` |

A filter resolves detail down to roughly `2*Fs/taps`; fit lower by using more taps.


The fit band's two ends are separate fields and can be typed one at a time: one end alone is
kept on screen and is not yet a band (the default applies), and it is an error only when
Measure or Fit is pressed with one end still missing.

### Fewest taps

For hardware with a tap limit, or to keep the filter's delay down, set `MaxCoefficients = N` (the
window's **Fewest taps up to** field; blank is off). `NumCoefficients` is then ignored:

1. The fit is run at N taps. If it fails, nothing shorter is tried and that fit is kept, failed.
2. If it passes, the shorter lengths 33, 65, 129, ... below N are bisected for the shortest that still
   passes. That one is stored.

Each length tried is a whole fit, speaker measurement included — about `1 + log2(lengths)` fits, four
for N = 513. Every length is fitted over the same band (by default the band N taps would get), so a
short filter is judged on what the long one was. Bisection assumes a longer filter never does worse;
`results.search` (`candidates`, `tried`, `passed`, `max_error_db`, `found`, `stopped`) and the report's
"Tap search" line list every length tried and how it did, so the assumption can be checked. **Stop**
ends the search with the shortest passing length found so far. An even N is not exceeded: 512 means
at most 511 taps.

## Speaker protection

| Option | Default | Effect |
| --- | --- | --- |
| `ProbeVoltage` | engine `ExcitationVoltage` | chirp amplitude |
| `MaxDriveVoltage` | `ProbeVoltage`, never above the rig's output ceiling | nothing above it is played: a probe above it is refused before anything plays, and a filtered waveform that would exceed it is scaled down first |
| `MaxBoostDb` | 12 | most the filter may lift any frequency above its mean passband gain |
| `MaxCutDb` | 60 | most the filter may attenuate below its largest gain |
| `NoBoostBelowHz`, `NoBoostAboveHz` | none | outside these the filter may cut but never lifts. Outside the fitted band it never lifts regardless |
| `MaxStepDb` | 6 | largest change at any frequency per iteration |
| `MaxSplDb` | Inf | abort when a recording's peak-equivalent level exceeds it. Needs a measured microphone sensitivity (`calibrate_reference`); without one it is not enforced, and the log and the record say so |
| `AbortOnClipping` | true | abort when the recording looks clipped |

The fitted filter is peak-referenced, so by itself it only attenuates. `MaxBoostDb` matters because a
stimulus is renormalized after filtering: the further the filter lifts one region above the rest of
its passband, the more of the drive that region takes.

Points where a limit held the correction are reported (`fit.limited`, `fit.limitsHit`, circles on the
plot, a line in the report). A target the limits put out of reach finishes failed rather than being
forced.

The run is atomic: an error, a protection abort or Abort leaves the calibration exactly as it was.

## The window

Left: target, fit settings, protection limits, the actions, and the last result in words. A blank
option field means "the default".

Right, all redrawn live — once when each filter has been designed, and again when it has been measured:

| Plot | Shows |
| --- | --- |
| Response | target and tolerance band, the speaker alone, and the speaker through the current filter. Earlier iterations stay on screen, faded, so the response can be watched closing on the target. Circles mark points a limit is holding |
| Filter gain | the filter being made, in dB re its peak: the gain asked of it (dotted), the ceiling the protection limits allow (dashed), and what the FIR realizes; earlier iterations faded |
| Filter impulse response | the FIR taps, centred on the main tap, against time in ms |
| Error | measured minus target against frequency, with the tolerance |
| Convergence | worst error per iteration against the tolerance |

The titles and the status line name the iteration and what is happening in it ("filter designed ...
Measuring", then the worst error). Opening the window on a calibration that already holds a fit draws
the same plots from the stored record.

| Button | Does |
| --- | --- |
| Measure Speaker | one chirp; shows the speaker against the target; stores nothing |
| Fit | the loop above |
| Stop | ends the fit early and keeps the best filter so far |
| Abort | stops at the next acquisition and discards the run |
| Export Filter... | `.mat` with `coefficients`, `sampleRate`, `grpDelay` and the full record |
| Copy Taps | taps to the clipboard |
| Save... | the calibration with the fitted filter in it, as a `.esgc` |

## Headless

```matlab
eng = stimgen.calibration.Engine(adapter);
t   = stimgen.calibration.TargetShape.bandpass([2000 16000], 24);
r   = eng.fit_shaped_filter(t, ToleranceDb=1.5, MaxBoostDb=9, NoBoostBelowHz=1000);
fprintf('%s: worst error %.1f -> %.1f dB\n', r.fit.stopReason, ...
    r.fit.unfiltered_max_error_db, r.fit.max_error_db);

y = eng.apply_shaped_filter(x, eng.Fs);     % aligned to x, never louder than x
eng.save('rig.esgc');
```

`FilterShaper(eng, Show=false)` wraps the same call with `Target`, `FitOptions`, `measure`, `fit`,
`export_filter`, `save_calibration` and `describe`.

## The stored record

`CalibrationData.shapedFilter` (`.esgc` schema version 5):

- `filter`, `grpDelay` — the `digitalFilter` and its group delay in samples
- `target`, `targetText` — `TargetShape.to_struct()` and a one-line description
- `design` — taps, method, band, `sampleRate`, and every tolerance and limit the fit ran under
- `fit` — `frequency`, `target_db`, `speaker_db`, `achieved_db`, `error_db`, `filter_db`,
  `required_db` and `ceiling_db` (the gain asked of the filter and the limit on it, dB re the filter's
  peak), `limited`, `two_sided`; `history_achieved_db` and `history_filter_db` (one column per
  iteration); `max_error_db`, `rms_error_db`, `unfiltered_max_error_db`; `iteration`, `iterations`,
  the per-iteration histories; `passed`, `stopReason`, `limitsHit`; the voltages used, `peakLevelDb`,
  `fittedOn`, `measuredWith`

The filter realizes its fitted magnitude only at `design.sampleRate`; `apply_shaped_filter` refuses a
waveform at another rate. Re-sweeping a lookup table does not remove it: it is a direct measurement,
not derived from a table. `Engine.describe()` reports it.

## Playing a stimulus through it

A stimulus opts in with `OutputFilter = "shaped"` (the **Output Filter** row of its panel, in the
Level section; `"equalizer"` is the default and is what every stimulus did before):

```matlab
n = stimgen.Noise('Fs', eng.Fs, 'HighPass', 500, 'LowPass', 32000);
n.Calibration  = cal;            % a calibration holding a fitted shaped filter
n.OutputFilter = "shaped";
```

- **What changes.** The shaped filter takes the equalizer's place. It already contains the speaker
  correction, so the two are alternatives and are never cascaded.
- **Level.** The rule is the equalizer's: filter, renormalize, scale to the tone table's voltage.
  `SoundLevel` is the level of the whole shaped stimulus, so narrowing the band raises the passband
  to keep the total. The anchor is the same too (the table at `ReferenceFrequency`), with the same
  caveat: it is exact for a flat spectrum, and a narrow shape whose passband sits where the speaker's
  sensitivity differs from the reference is off by that difference. Check a level that matters with
  `stimgen.SpotCheck`.
- **Where it applies.** Every reader of the calibration's filter honours the choice: the
  filter-calibrated stimulus classes (`Noise`, `AMnoise`, `AttackModNoise`, `TORC`, `DMR`, `FMtone`,
  `SoundFile` and `Patch` in their `"Filtered"` mode, `ContinuousNoise`, the `Background*`
  modulations), a stimulus's noise `Background` (which follows the stimulus's choice, and gets a
  different `Key`, so two stimuli share a background only when they chose alike), and
  `stimgen.stream.NoiseGenerator`. The row is offered only where it changes the waveform; a tone or
  click has none unless it is embedded in a noise background.
- **No silent fallback.** `"shaped"` with no shaped filter in the calibration is an error at
  generation (`stimgen:util:noShapedFilter`) and the waveform is dropped, never played flat. A filter
  fitted at another sample rate is refused the same way the equalizer is.
- **Saved.** The choice is stored in `.spl` banks and in every presentation log's generation record
  (`OutputFilter`). A bank written before the property existed loads as `"equalizer"`.

All six readers go through one function, `stimgen.util.output_filter_view(calData, which)`, which
returns the calibration data with the chosen filter in the equalizer's fields.

`Engine.apply_shaped_filter` remains for filtering a waveform in a script, and Export for loading the
taps into a hardware FIR.

## Drawing a fit yourself

`fit_shaped_filter(..., IterationFcn=@f)` calls `f(run)` after the speaker is measured
(`run.phase == "speaker"`), then twice per iteration: `"designed"` (with `coefficients`, `filter_db`,
`required_db`, `ceiling_db`) and `"measured"` (with `achieved_db`, `error_db`, `max_error_db` and the
histories). The window is built on nothing else. An error in the callback is logged and ignored.
