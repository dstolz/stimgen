# stimgen.calibration

## What Is Calibration And Why Do You Need It

Calibration measures the relationship between the voltage your hardware outputs and the actual sound pressure level (SPL) it produces at the speaker or earphone. Without calibration, there is no reliable way to know what level a stimulus will be in dB SPL.

The result of a calibration session is a `.esgc` file. When your experiment loads that file, the software automatically scales stimulus voltages so that tones, clicks, or other signals are delivered at the levels you request.

## What You Need Before Starting

### Hardware

- A **measurement microphone** positioned at the location where sound levels matter (e.g. at the animal's ear, or inside a sound delivery tube).
- A **calibration source** (pistonphone or sound level calibrator) that produces a known SPL at a known frequency — most commonly 94 dB SPL at 1000 Hz. This is used to measure how sensitive your microphone is.
- The **speaker or earphone** you will use in experiments, connected to your data acquisition hardware and driven through the same amplifier chain you use experimentally.

### Software

- If using TDT or similar hardware: a host application **protocol file** (`.eprot`) that includes the calibration-capable hardware interface. See [stimgen_CalibrationGui.md](stimgen_CalibrationGui.md) for exact interface requirements.
- If using a Windows sound card: no protocol file is needed — use `WindowsSoundCardAdapter` directly.

---

## Workflow 1: GUI (Recommended For New Users)

The calibration GUI is the easiest starting point. It walks you through each step interactively.

### Step 1 — Open the GUI

In the MATLAB command window:

```matlab
stimgen.calibration.CalibrationGui()
```

The GUI opens. All calibration buttons will be disabled until hardware is connected.

### Step 2 — Connect Hardware

In the GUI menu: **File > Initialize Runtime From Protocol...**

Select your `.eprot` protocol file. The GUI will connect to the hardware interface defined in that file and attempt to attach a calibration adapter automatically.

When successful, the status bar at the bottom of the GUI will say something like *"Adapter attached. Ready for live calibration."* and the calibration buttons will become active.

If the buttons stay disabled, the protocol does not meet the hardware requirements — see [stimgen_CalibrationGui.md](stimgen_CalibrationGui.md) for troubleshooting.

> **No protocol file?** If you are using a Windows sound card, see [Workflow 2](#workflow-2-programmatic) below. The GUI currently does not support `WindowsSoundCardAdapter` through the menu; use the programmatic path instead.

### Step 3 — Set Parameters

Before measuring, fill in the fields on the left side of the GUI:

| Field | What it means | Typical value |
|---|---|---|
| Reference Level | SPL your calibrator produces | 94 dB |
| Reference Frequency | Frequency your calibrator uses | 1000 Hz |
| Mic Sensitivity | Will be measured automatically in the next step | leave as-is |
| Normative Level | Target SPL your system should be calibrated to reach | 80 dB |
| Excitation Voltage | Voltage amplitude used during calibration sweeps | 1 V |

### Step 4 — Measure Reference

Place the acoustic calibrator (e.g. PCB CAL150, B&K 4231) on the microphone and turn it on. It must be set to the same frequency and level as the *Reference Frequency* and *Reference Level* fields.

Click **Measure Reference** and confirm the prompt. Nothing is played through the speaker: the reference tone comes from the calibrator, and the software only records the microphone for one second, reads the level at the reference frequency, and computes the microphone sensitivity (V/Pa). The *Mic Sensitivity* field will update automatically.

If the recording contains no tone at the reference frequency, the step fails with `stimgen:calibration:Engine:noReferenceTone` rather than storing a meaningless sensitivity — check that the calibrator is switched on and seated, and that the microphone reaches the acquisition input.

Remove the calibrator after this step and position the microphone at your experimental measurement point.

### Step 4b — Measure Background (optional, recommended)

With the calibrator removed, the microphone where it will sit during an experiment, and the rig running as it normally does, click **Measure Background**. Nothing is played: this records the noise floor that every later measurement sits on top of, and it is the only step whose answer changes when someone leaves a fan on.

The dialog asks for the record duration, how many records to take, and the prominence a spectral peak needs to be called tonal. The defaults (2 s, 3 records, 6 dB) are reasonable for a sound-attenuating booth.

What comes back, on the transfer panel and in a summary dialog:

- **broadband level, unweighted and A-weighted.** The gap between them is how much of the noise is where hearing is. A floor that is 62 dB SPL but 47 dB(A) is almost all low-frequency rumble.
- **fractional-octave band levels.** This is the comparable form — read a stimulus spectrum against it to see which parts of a stimulus are actually clear of the room.
- **tonal components,** with their levels integrated over the analysis window's main lobe (so the level does not depend on `SpectralFftLength` zero-padding) and their frequencies refined below the FFT bin spacing, and a note when they line up with 50 or 60 Hz mains harmonics. Hum is the one background component that is nearly always the rig's own wiring rather than the room, and it is fixed by grounding, not by acoustic treatment.
- **acquisition health** — DC offset, crest factor, headroom to full scale, and whether the input is quantizer-limited. A "silent" room measured through a converter that has run out of bits is measuring the converter.
- **stability** across the records. If the level moved several dB between them, something intermittent is running and one number will not describe it.

The result is stored as `background` in the calibration and saved with it, so a `.esgc` records the floor its tables were measured over. It does not change `CalibrationTimestamp` — a background capture does not re-date the transfer measurements. In `CalibrationGui` it has a tab of its own, so it stays on screen alongside the transfer curves rather than replacing them.

### Step 5 — Calibrate Tones

Click **Calibrate Tones**. A dialog will ask for:

- **Frequency vector** — the frequencies to sweep (e.g. `logspace(2, 4, 50)` for 50 points from 100 Hz to 10 kHz). Leave blank for the default: 50 log-spaced points from 100 Hz to 51.2 kHz, less those at or above half the sample rate (44 points to 23.9 kHz at 48 kHz; 49 points to 45.1 kHz at 97 656.25 Hz; all 50 at 195 312.5 Hz, where the sweep stops at 51.2 kHz, well short of Nyquist). A frequency you enter at or above half the sample rate is dropped with a log line: it cannot be produced.
- **Repeat count** — how many measurements to average per frequency (default 1; use 3–5 for noisy environments).

The sweep runs automatically. Progress is shown in the MATLAB command window. A transfer curve appears on the right plot when complete.

With **Iterative Level Refinement** checked (beside Calibrate Tones), the dialog also asks for a pass limit and a target accuracy in dB, and the sweep is followed by an automatic refinement: the finished table is tested at its own points — each played at the drive voltage the table asks for, exactly as an experiment would — and corrected from the level errors that come back, repeating until every point lands within the target or the pass limit is reached. This removes what a one-shot sweep cannot see: gain that does not scale exactly as `20*log10(V)` between the excitation voltage the sweep played at and the drive the table actually commands (amplifier or speaker compression, typically). The table is always left in the state the last test pass verified, and Stop or an error restores the unrefined table. The same toggle applies to **Calibrate Clicks**.

### Step 6 — Test The Tone Table

Click **Test Tones**. This is the step that tells you whether the calibration works: the software asks the table what voltage each test frequency needs for a requested dB SPL, plays a tone at exactly that voltage, measures it, and reports the difference. It is the same lookup a `Tone` stimulus goes through in an experiment.

A dialog asks for test frequencies, requested levels, and an average count. Leave the first two blank — the defaults are the ones worth running:

- **Frequencies** default to the geometric midpoints between the calibrated points. Testing *at* the calibrated frequencies would only confirm that the interpolant passes through its own knots; halfway between two of them is where the interpolation is actually deciding the level.
- **Levels** default to the Normative Value and 10 and 20 dB below it, which also checks that level scales correctly with drive voltage away from the normative point.

The status line reports PASS/FAIL, the worst error and where it happened, and the mean bias, against a 3 dB tolerance. A uniform bias points at the reference measurement or the Normative Value; scattered errors point at a tone sweep too sparse for the response's structure — recalibrate with a finer frequency list. The result is stored in the calibration as `toneTest`, so the saved file records that its table was verified.

Points needing more than Max Output Voltage are skipped rather than played, and reported; points that come back below the SNR floor are measured but left out of the verdict.

### Step 7 — Optional Additional Calibrations

These are not required for basic tone delivery but improve accuracy for specialized stimuli:

- **Calibrate Clicks** — sweep across click durations. Dialog collects a duration vector (in ms) and repeat count. Leave the vector blank for the default octave series from 0.01 ms to 5.12 ms. Any requested duration shorter than one sample at the current sample rate is skipped, and the skipped values are listed in the log. Click levels are **peak-equivalent SPL (dB peSPL)**: the largest excursion of the recorded click, from zero, read as the rms of a sine with the same peak (peak ÷ √2). Every plot and readout of a click level — the sweep and table panels, the click LUT test, a ClickTrain's Sound Level, and a spot check or capture of a click — is labelled dB peSPL to keep it apart from the rms dB SPL of tones and noise.
- **Test Clicks** — the click counterpart of Test Tones, and worth running for the same reason: clicks are played at the drive voltages the click table asks for and the peak levels that come back are compared to the levels requested. Defaults probe midway between the calibrated durations, at three levels. Short durations at low levels are the first to fall below the SNR floor, and are reported as excluded rather than failed. Stored as `clickTest`. Enabled once a click calibration exists and hardware is attached.
- **Calibrate Swept Sine** — broadband transfer function measurement. Dialog collects chirp duration and repeat count.
- **Design Filter** — designs an equalization FIR filter from the tone LUT, or from the swept sine LUT if no tone calibration exists. Requires one of those two calibrations to have already completed. A dialog collects the design options (filter length, design method, interpolation, smoothing, correction limit, band — see [Reference: Filter Design Options](#reference-filter-design-options)), and the result opens in `fvtool`.
- **Test Filter** — verifies the equalizer empirically, whichever table it was designed from: a swept sine is played raw and again through the filter (`Engine.test_filter`), and the ripple of the equalized response is reported against the speaker's own and stored as `filterTest`. It does not play discrete tones; that is Test Tones, which checks the tone table and is stored as `toneTest`. A redesign removes `filterTest`, since that record described the previous filter. Enabled once a filter exists and hardware is attached.

**Test Tones** (Step 6 above) follows Tone Lookup From Swept Sine, so after switching a rig to the swept sine table, re-run it: the table serving tone lookups has changed, and it is the one that now has to be right.

### Step 8 — Save

Write what the tables cannot say into the **Notes** box at the bottom of the
controls column first — the speaker, the microphone, where they stood — then
**File > Save .esgc** to save the calibration to disk. Use a descriptive
filename that identifies the rig and date, e.g.
`Rig3_earphone_2026-05-08.esgc`. The notes go into the file and come back with
it.

**File > Print Calibration Summary** writes the whole calibration to the
command window as text — settings, table spans, verification verdicts and the
notes — for pasting into a lab notebook. It is the same report `eng.describe`
gives at the prompt (see [Step 9](#step-9--read-it-back-in-words)).

---

## Workflow 2: Programmatic

Use this path when you want to script calibration, run it headlessly, or use a Windows sound card.

### Step 1 — Create An Adapter

Choose the adapter that matches your hardware:

**Windows sound card** (simplest — no host-provided hardware interface needed):

```matlab
adapter = stimgen.calibration.WindowsSoundCardAdapter( ...
    SampleRate=48000, ...   % must match your device's native rate
    Device="", ...          % empty string uses the system default device
    InputChannel=1);        % microphone input channel index
```

**Lab hardware via a host application.** stimgen ships no hardware-specific adapter; the host provides one implementing `HwAdapter`. A typical pattern:

```matlab
protocol = host.loadProtocol('MyProtocol.eprot');
host.connect();
adapter = host.calibrationAdapter();
```

To support a different device, subclass `stimgen.calibration.HwAdapter` and implement `sample_rate()` and `play_and_record(signal)`. `record(nSamples)` — used by the reference measurement, which must not drive the speaker — is concrete and defaults to a silent `play_and_record`, so it only needs overriding if the device can acquire without arming its output.

Two more concrete methods describe the converters' ranges, and both default to `NaN` ("not known"):

- `full_scale()` — the largest `|signal|` `play_and_record` can reproduce. The engine's output ceiling is `min(MaxOutputVoltage, full_scale())`: excitation headroom and its clipping flag are judged against it, `test_tones`/`test_clicks` skip points whose drive exceeds it, and `play_and_capture` warns about a waveform beyond it.
- `input_range()` — the largest `|response|` the input records before saturating. Response headroom, the response clipping flag, the background's headroom, and the live monitor's clipping rails use it; when it is `NaN` they fall back to `MaxOutputVoltage`, the assumption they always made.

`eng.output_ceiling()` returns the first of these ceilings, and is what the live monitor and every view of a committed table draw. An adapter that overrides neither behaves exactly as before. `WindowsSoundCardAdapter` reports 1 for both (digital full scale), and its `play_and_record` **errors** (`stimgen:calibration:WindowsSoundCardAdapter:outOfRange`) on a signal beyond ±1 rather than clamping it: a clipped excitation would be measured as if it were the waveform the table says was played, and every drive voltage in the table would be wrong. The error aborts the run, and runs are atomic, so the previous table survives. On a sound card, keep `ExcitationVoltage` at 1 or below. The headroom records carry the ceilings they were judged against as `assumedFullScaleV` (output) and `assumedInputFullScaleV` (input).

### Step 2 — Create An Engine

```matlab
eng = stimgen.calibration.Engine(adapter);
```

### Step 3 — Configure The Engine

Set parameters before running any measurements. All parameters have defaults; only change what differs from the defaults:

```matlab
eng.set_configuration( ...
    ReferenceLevel=94, ...      % dB SPL your calibrator produces (default 94)
    ReferenceFrequency=1000, ...% Hz (default 1000)
    NormativeValue=80, ...      % target SPL for the experiment (default 80)
    ExcitationVoltage=1, ...    % volts; reduce if clipping warnings appear (default 1)
    MaxOutputVoltage=10, ...    % volts the rig can actually produce (default 10)
    AdcGain=20, ...             % dB of input-stage gain, recorded only (default 0)
    DacAttenuation=0, ...       % dB of output-stage attenuation, recorded only (default 0)
    AcCoupleResponse=true, ...  % high-pass the acquired record before analysis (default false)
    AcCoupleFrequency=20, ...   % Hz corner of that high-pass (default 20)
    AmbientTemperature=20, ...  % deg C of the test space; sets the speed of
                            ... % sound distances are derived at (default 20)
    SpectralWindow="auto", ...  % taper every spectral estimator applies (default "auto")
    SpectralFftLength=0, ...    % transform-length floor; 0 = automatic (default 0)
    Notes="Rig 3, ES1 at 10 cm on axis", ...  % free text saved with the tables
    ShowLivePlots=true);        % broadcast progress during sweeps (default false)
```

`AcCoupleResponse` high-passes every acquired record before anything is computed
from it, at every acquisition site: the reference, the background, the tone and
click sweeps, the swept sine, and both verification runs. Turn it on when the
input stage carries a DC offset or a wandering baseline — either adds to the
measured RMS, biases the cross-correlation that segments a burst train, and puts
low-frequency energy in the spectrum that leaks into the lowest analysis bins.
Drift is the case subtracting a mean cannot reach: wander over a record averages
to nearly nothing, so a mean subtraction leaves it in place. It is off by default
so an existing rig's numbers do not change underneath it, and it applies only to
what is measured next; nothing already in the tables is re-analyzed.

The filter is a second-order Butterworth run forwards and backwards, so it shifts
nothing in time — the per-burst analysis windows and the conduction-delay probe
still find the response where they expect it, which a causal high-pass would break.
Set `AcCoupleFrequency` well below the lowest frequency you calibrate: the response
is already about 3 dB down at the corner itself. The record's mean is removed before
it is filtered, so the filter never has to settle across a large DC step at the
record's edges, and a record too short to filter keeps that mean removal alone.

Two things it deliberately does not do. `measure_background` is handed the record
as acquired either way — its analysis already removes each record's mean and
reports it as `dc_offset_v`, which coupling first would zero out, and its band
levels are meant to describe the floor the room actually has — so there only the
record kept for display follows the setting. And whatever the setting, the
`LiveUpdate` metrics report `dc_v` (the offset still in `Response`),
`dc_removed_v` (what was taken off it) and `ac_coupled_hz` (the corner it was
filtered at), the last two NaN when the record was not coupled, which
`LiveMonitor` states in the waveform title so the option's effect is legible
rather than inferred.

#### Spectral Analysis Settings

`SpectralWindow` and `SpectralFftLength` decide how an acquired record is turned
into a spectrum, and so what every level read out of a transform becomes: the
tone measurement written into the LUT (`Engine.spectral_rms`), the SNR and noise
floor (`estimate_noise_snr_`), the THD and harmonic levels
(`estimate_harmonics_`), the background Welch analysis, and the spectrum panel
`LiveMonitor` draws. They are resolved through
[`stimgen.calibration.SpectralOptions`](../+stimgen/+calibration/SpectralOptions.m),
which `eng.spectral_options()` returns.

Both defaults mean "leave each estimator with the choice it makes for itself",
so an engine that has never been configured produces exactly the numbers it did
before these settings existed:

```matlab
eng.set_configuration(SpectralWindow="hann", SpectralFftLength=2^16);
s = eng.spectral_options();     % the two, as one value object
w = s.taper(numel(y), "flattop");            % window vector for a record
n = s.transform_length(2^nextpow2(numel(y))); % transform length to use
```

The window is what trades amplitude accuracy against frequency resolution. Flat
top — the automatic choice wherever a *level* is measured — puts a tone within
about 0.01 dB of its true amplitude wherever it falls between bins, at the cost
of a main lobe too wide to separate close components. Hann (the automatic choice
for the Welch averages that measure a *floor*), Hamming, Blackman and
Blackman-Harris suppress progressively more leakage at progressively worse
amplitude accuracy. Rectangular is no taper at all: the sharpest resolution and
the worst leakage, right only for a signal exactly periodic in the record.
Reading a 4 kHz tone with Hann instead of flat top moves it by roughly 0.2 dB,
which is the scale of what changing this costs.

`SpectralFftLength` is a **floor** on the transform length, not a replacement for
it. It can only zero-pad further and never truncates, because a transform
shorter than the record would make MATLAB wrap the record modulo the transform
length and fold one part of the signal onto another. Padding buys finer bin
spacing — a more precisely placed peak and a smoother curve — not resolution the
record did not already contain.

Both apply to what is measured next; nothing already in a lookup table is
recomputed, so tables measured under different windows should not be mixed. Both
are saved in the `.esgc` file, so a calibration records how its tables were
analysed, and both ride in the `LiveUpdate` context, so a renderer transforms a
record the same way the engine measured it rather than computing a second,
differing number. A file written before these settings existed loads with the
automatic behavior, which is what it was measured under.

`ShowLivePlots` does not itself draw anything. It gates a `LiveUpdate` event that
the engine broadcasts for every measurement; attach a
[`stimgen.calibration.LiveMonitor`](#watching-a-run) to render it, or listen to it
yourself to log or forward progress.

### Step 4 — Measure The Microphone Reference

Place the acoustic calibrator on the microphone and turn it on, then:

```matlab
eng.calibrate_reference();
```

This records only — nothing is played. The tone is produced by the calibrator, so the recorded level at `ReferenceFrequency` is by definition `ReferenceLevel` dB SPL, which is what makes `MicSensitivity` (V/Pa) computable. A recording with no tone at `ReferenceFrequency` (SNR below 20 dB) raises `stimgen:calibration:Engine:noReferenceTone` instead of storing a sensitivity derived from noise. Remove the calibrator after this step.

The acquisition goes through `HwAdapter.record()`, whose default implementation is a silent `play_and_record`; a backend that can acquire without arming its output may override it.

#### Where `ReferenceLevel` enters — and where it must not

`ReferenceLevel` describes the **calibrator**, not the level scale. It is read in exactly
one place, here, to turn the recorded volts into a sensitivity:

```
pressure       = 20e-6 * 10^(ReferenceLevel/20)     % Pa the calibrator produces
MicSensitivity = recorded_volts / pressure          % V/Pa
```

Every level afterwards is read through `Engine.volts_to_spl`, which knows only the
20 µPa reference:

```
dB SPL = 20*log10( (volts / MicSensitivity) / 20e-6 )
```

So a 94 dB calibrator and a 114 dB one give *different* sensitivities for the same
microphone — which is the point — and *identical* levels from it afterwards, which is
also the point.

> **Fixed in schema version 2.** Earlier versions added `ReferenceLevel` to the level
> formula as well, counting the calibrator twice. The error is exactly
> `ReferenceLevel - 94` dB: nothing at the default 94 dB setting, and 20 dB on a 114 dB
> calibrator — in the direction that makes the rig play *quieter* than requested.
> `Engine.load` warns when it opens a version 1 file whose `ReferenceLevel` is not 94;
> those calibrations should be re-measured. Files taken at 94 dB are unaffected.

### Step 4b — Measure The Background (optional, recommended)

With the calibrator off the microphone and the rig in the state an experiment would find it:

```matlab
r = eng.measure_background();          % 2 s x 3 records, third-octave bands
r = eng.measure_background(5, 5, FractionalOctave=12, TonalProminenceDb=8);

fprintf('%.1f dB SPL, %.1f dB(A)\n', r.spl_db, r.spl_dba);
fprintf('worst band %.0f Hz at %.1f dB SPL\n', ...
    r.worst_band.frequency, r.worst_band.level_db);
disp(r.flags);                         % findings worth acting on, if any
```

This also records only. It power-averages the records' spectra into fractional-octave band levels, computes the broadband level both unweighted and A-weighted, picks out tonal components against a running-median local floor, and checks the acquisition chain itself — DC offset, crest factor, headroom, and whether the input has run out of quantization steps. An all-zero record raises `stimgen:calibration:Engine:silentAcquisition` rather than reporting a floor of `-Inf` dB: a microphone always returns something, so zeros mean it is not reaching the input.

The result is stored in `CalibrationData.background` and saved with the calibration. It does not set `CalibrationTimestamp` — the transfer measurements have not been re-dated by it.

Run it against the levels you intend to use: `r.bands.snr_at_normative_db` is the margin each band has at `NormativeValue`, and `r.headroom_to_normative_db` is that margin broadband.

### Step 5 — Calibrate Tones

```matlab
% Default: 50 log-spaced points from 100 Hz to 51.2 kHz, less those at or
% above Fs/2 (44 points to 23.9 kHz at 48 kHz), 1 pass:
eng.calibrate_tones();

% Custom frequency vector, 3 passes (measurements averaged per point):
freqs = logspace(log10(500), log10(20000), 40);
eng.calibrate_tones(freqs, 3);

% Longer bursts and gaps, and a shorter train for a small output buffer:
eng.calibrate_tones(freqs, 3, BurstDuration=0.2, GapDuration=0.1, ...
    MaxSequenceDuration=1);
```

The whole sweep is pregenerated as a train of gated tone bursts separated by
silence and played with **one `play_and_record` per pass**, rather than one
hardware transaction per frequency. Each burst is then cut back out of the
recording at its known position — offset by the rig's conduction delay — and
measured spectrally over its steady-state middle. That per-burst estimate
is the same flat-top periodogram the per-frequency version used, so the LUT
stays on its original scale and remains directly comparable to the swept-sine
LUT.

The conduction delay — acoustic propagation from the speaker to the
microphone plus the converters' round-trip latency, as one bulk offset — is
measured **per acquisition**, from a brief probe click embedded at the head
of every train the run plays. A click is the right probe because its
autocorrelation is a single sharp peak; estimating the delay from the tone
train itself (which is what earlier versions did) gives the correlation a
quasi-periodic ridge to wander along, and every analysis window then lands
early by the unaccounted delay — visibly including pre-response silence in
the waveform panel's measured span. The arrival is located by the
correlation's *first arrival*, not its largest peak: the correlation at
negative lags — measured just before the excitation played, so noise by
definition — sets a detection threshold with its largest peak, and the first
causal run that rises above it is the direct arrival. Picking the
correlation's maximum instead would follow the strongest return, which speaker
ringing or a room reflection can place after the direct arrival, overstating
the delay and the distance derived from it. The delay itself is then read off
the response waveform at that arrival: a line is fit to the leading edge of
the response's first lobe (between 20% and 80% of the lobe's peak) and the
delay is where that line crosses the pre-click noise floor (3× the robust
standard deviation of the samples recorded before the click played). A
threshold crossing — on the correlation or on the waveform — dates a
gradually rising response by wherever it happens to clear the threshold,
which reads late by a fraction of the rise; the extrapolated edge does not,
and it resolves the delay below one sample (`delay_s` is sub-sample,
`delay_samples` the nearest whole sample the segmentation uses). The
Conduction Delay panel draws that fitted edge over the probe response. Note
that the correlation curve rises one click-width *before* the response does,
by construction — at lag L it already overlaps samples up to L plus the
click's length — so its toe is not the onset. The probe rides in the very record it
corrects because acquisition latency is only guaranteed *within* a record:
it can differ with record length and buffer size, so a delay measured on
one record cannot be assumed for another. Each measurement lands in the
engine's observable `ConductionDelay` property as it happens; the run's
median and spread are logged and recorded in the committed table as
`tone.conduction_delay_s` / `tone.conduction_delay_sd_s`. If a record's
click response cannot be trusted (nothing above the noise, or nothing
within the search bound aligns), that record is warned about and falls
back to whole-record cross-correlation. `measure_conduction_delay` remains
as a standalone probe for checking a rig by hand — from the command line, or
from the CalibrationGui's **Measure Conduction Delay** button, which reports
the delay and the air path it implies in a dialog. It shares the same
estimator, so the two cannot disagree about what a latency is. Nothing
consumes the standalone reading: a tone run always measures its own.

Every reading carries the conditions its distance was read under —
`temperature_c`, `speed_of_sound_ms` and `path_m` alongside `delay_s` — so a
[temperature](#reference-engine-parameters) changed afterwards cannot restate
an old measurement as a distance it never implied. The standalone probe also
returns a second output, the evidence behind the verdict:

```matlab
[info, diag] = eng.measure_conduction_delay();
plot(diag.lag_ms, diag.corr);   % the correlation the lag was chosen from
```

`diag` carries that correlation over every lag searched (normalized to its own
peak), the detection threshold the arrival had to rise above
(`corr_threshold`, on the same normalized scale), the probe-region record on
the same click-anchored lag axis (`probe_v`, `probe_lag0_ms`), the bound it
was searched to, and the peak and noise the verdict compared. It is also broadcast as the `LiveUpdate` payload's
`Latency`, so `LiveMonitor` draws the same panel live or after the fact — see
[the GUI guide](stimgen_CalibrationGui.md#measuring-it-on-its-own). It is
returned rather than stored on `ConductionDelay`, because a tone sweep fills
that property once per acquisition and a curve per acquisition is not a rig
fact worth keeping.

Bursts are separated in *time*, not in frequency, so the analysis holds for any
frequency list: adjacent points may sit closer together than their spectral
lobes are wide.

| Option | Default | Meaning |
|---|---|---|
| `BurstDuration` | 0.1 s | Length of each tone burst. The gate is four carrier periods, so the steady-state middle shrinks toward the bottom of the sweep |
| `GapDuration` | 0.05 s | Silence before, between, and after bursts. Also bounds the delay search — raise it if the device's round-trip latency exceeds it |
| `MaxSequenceDuration` | 2 s | Longest single train. Sweeps longer than this are split into consecutive trains, which keeps the excitation inside a fixed hardware output buffer such as an RPvds serial buffer |

Each burst's steady-state span excludes only its own gating ramp; if that
would leave too little of the burst to estimate a level from, the whole
burst is measured instead. The spectral estimate at the burst's own
frequency is inherently robust to onset transients, so no separate guard
window is needed.

Two error paths are specific to this arrangement:

- `stimgen:calibration:Engine:sequenceTooLong` — `MaxSequenceDuration` cannot
  hold even one burst with its gaps.
- A warning that an acquisition's conduction delay probe could not be trusted
  (no click response above the noise, or nothing within the search bound
  aligns), after which that acquisition falls back to whole-record
  cross-correlation. If the true delay exceeds the bound, increase
  `GapDuration`.


#### What a sweep refuses, and what it records

A sweep commits a table only from measurements it can stand behind:

- **Frequencies at or above half the sample rate are dropped** (logged) from a list you pass,
  as they always were from the default list. Such a tone cannot be produced; the samples are
  its alias. A list with nothing left raises `stimgen:calibration:Engine:noUsableFrequencies`.
- **`ExcitationVoltage` above the output ceiling is refused** before anything is played
  (`stimgen:calibration:Engine:excitationAboveCeiling`). The ceiling is
  `eng.output_ceiling()`: `MaxOutputVoltage`, lowered to the adapter's `full_scale()` when it
  reports one. A clipped excitation would be credited with the full voltage.
- **No measured microphone sensitivity is said, once per sweep.** The sweep still runs, but
  its levels are on the 1 V/Pa placeholder and are not dB SPL.
- **Clipping is logged when the sweep commits**, not only stored.
  `metrics.clipping_headroom` is the worst case over the sweep's points and repeats (largest
  peak, smallest margin), not their mean.
- **A click that is not in its record is refused**
  (`stimgen:calibration:Engine:noClickResponse`): the click sweep measures the record's peak,
  and with nothing there, or with a rig whose latency carries the response past the end of
  the record, that peak is noise. `calibrate_clicks(durs, n, RecordDuration=0.2)` lengthens
  the record (default 0.05 s, click 10 ms in); `test_clicks` takes the same option.

Each table records the sensitivity it was solved on and when (`mic_sensitivity`,
`mic_sensitivity_known`, `measured_on`). Measuring the reference again does not rescale the
tables already there; it logs, per table, how far that table now sits from the new scale, and
the table has to be swept again. A table with a single point gives its voltage at that point
and raises `stimgen:calibration:Engine:singlePointTable` anywhere else.


Further details of what the tables hold:

- The click table is keyed on the duration actually played, a whole number of samples, and a
  click stimulus looks its voltage up the same way (30 µs at 48 kHz is one 20.8 µs sample).
- Each table also records the `sample_rate` it was measured at.
- A harmonic at or above half the sample rate is `NaN` in `h2_db`/`h3_db`, and `thd_db` is over
  the harmonics that are in the record.
- `bulk_delay_s` of the swept sine is the arrival time of the direct sound.
- The reflection list holds the strongest reflections found, in time order.
- Refining a table removes an equalization filter designed from it beforehand.
- `Engine.save` writes beside the target and moves the file over it.

### Step 6 — Test The Tone Table

```matlab
% Play tones at the voltages the LUT asks for and check what comes back.
% Both arguments may be [] -- see the note below on why the defaults matter.
r = eng.test_tones();                       % also stored in CalibrationData.toneTest
r = eng.test_tones([1400 5600], [50 60 70], RepeatCount=2, ToleranceDb=2);

fprintf('worst %.2f dB at %.0f Hz / %g dB SPL, bias %+.2f dB (passed: %d)\n', ...
    r.max_abs_error_db, r.worst.frequency, r.worst.level_db, r.bias_db, r.passed);
```

`test_tones` takes the drive voltage from `compute_adjusted_voltage("tone", f, level)` —
the same call `StimType.apply_calibration` makes — so it measures the level
normalization a real stimulus receives rather than a reimplementation of it. Which
table is exercised follows `ToneLutSource`; `results.lut_source` records which one it
was.

Both defaults are chosen to test what a sweep cannot check itself:

- **Frequencies** default to the geometric midpoints between successive LUT points.
  At the LUT's own frequencies `makima` reproduces the measurement by construction,
  so an error there is impossible and a pass there means nothing. Between them the
  interpolation is the only thing setting the level.
- **Levels** default to `NormativeValue - [20 10 0]`. The LUT is solved at
  `NormativeValue`; every other level comes from the `20*log10(V)` scaling in
  `compute_adjusted_voltage`, which a single-level test never exercises.

Other options: `RepeatCount`, `BurstDuration`, `GapDuration`, `MaxSequenceDuration`
(all as in `calibrate_tones`), `ToleranceDb` (default 3) and `MinSnrDb` (default 10).

Points needing more than `MaxOutputVoltage` are skipped rather than played — they
would clip, and clipping measures the amplifier, not the table — and are listed in
`results.skipped`. Points below `MinSnrDb` are measured but excluded from the verdict,
since noise reads *high* and would fail the test for something the LUT did not do.
Clipped points stay in the verdict: clipping reads low, and that error is real.

In `CalibrationGui` this runs from the **Test Tones** button.

### Step 6b — Refine The Tables (optional)

```matlab
% Iteratively test-and-correct the tone LUT at its own points until every
% point lands within tolerance (or MaxIterations tests have run):
r = eng.refine_tones(ToleranceDb=0.5, MaxIterations=4, RepeatCount=2);
fprintf('worst error %.2f -> %.2f dB in %d pass(es) (converged: %d)\n', ...
    r.initial_max_abs_error_db, r.final_max_abs_error_db, ...
    r.n_iterations, r.converged);

r = eng.refine_clicks();                % same loop for the click table
```

Where `test_tones` only reports the table's error, `refine_tones` removes it. Each
pass runs the test at the table's **own** points — the opposite of the test's
midpoint default, and deliberately so: at `NormativeValue` each knot plays at a
drive voltage different from the sweep's excitation voltage, so any departure from
the `20*log10(V)` level model between those two operating points (amplifier or
speaker compression is the usual cause) lands as a per-point error. A point
measured `e` dB high has its stored voltage scaled by `10^(-e/20)`; interpolation
between the corrected knots inherits the fix. Passes repeat until a test passes at
`ToleranceDb` (default 1 dB, tighter than the test's 3) or `MaxIterations`
(default 3) tests have run.

A correction is never applied after the final test, so the committed table is
always one a test just verified — `results.converged` says whether that test
passed. Cancellation or an error restores the table to its pre-refinement state.
Points that are unreachable at the refinement level or fall below `MinSnrDb` are
left uncorrected and counted in `results.n_unreliable`. Single-pass corrections
larger than `MaxCorrectionDb` (default 12 dB) are clamped and logged: an error
that size is usually a rig fault, not a table one. `refine_tones` follows
`ToneLutSource`, so it corrects the swept sine table when that table is serving
tone lookups. The refinement record is stored inside the refined table
(`CalibrationData.tone.refinement`, `.click.refinement` or
`.swept_sine.refinement`) and the final test remains in `toneTest`/`clickTest`.

In `CalibrationGui` this runs automatically after each sweep when **Iterative
Level Refinement** is checked; the sweep dialog collects the pass limit and
target accuracy.


Three rules keep a refinement from making a table worse:

- A point whose **test recording clipped** is not corrected. A clipped recording reads low, so
  correcting from it raised the drive on every pass. The point still counts against the test's
  verdict. `refinement.n_clipped` says how many.
- A correction that would take a point's drive **past the output ceiling** at the test level
  is not made (`refinement.n_ceiling_limited`); the point stays as tested.
- If the run **does not converge**, the table kept is the one whose own test scored best, with
  that test's record, not simply the last one corrected. `refinement.kept_iteration` names the
  pass and `final_max_abs_error_db` is its error.

### Step 7 — Optional Additional Calibrations

```matlab
% Click calibration (sweep over durations in seconds):
durs = [0.05 0.1 0.2 0.5 1.0] ./ 1000;  % 50 µs to 1 ms
eng.calibrate_clicks(durs, 3);

% ...and its own closed loop, the click counterpart of test_tones: plays a
% click at the voltage the LUT asks for and compares the peak level that
% comes back. Defaults probe midway between the calibrated durations, at
% NormativeValue and 10/20 dB below it.
r = eng.test_clicks();                  % also stored in CalibrationData.clickTest
r = eng.test_clicks([80 240] .* 1e-6, [60 70 80], RepeatCount=2);
fprintf('worst %.2f dB at %.1f us / %g dB SPL (passed: %d)\n', ...
    r.max_abs_error_db, r.worst.duration*1e6, r.worst.level_db, r.passed);

% Swept-sine (broadband transfer function, 1-second chirp, 4 averages):
eng.calibrate_swept_sine(1, [], 4);

% Serve tone lookups from the swept sine calibration instead of the direct
% tone table. Both LUTs are on the same SPL/voltage scale, so either can
% answer compute_adjusted_voltage("tone", ...). While set to "swept_sine"
% this OVERRIDES any direct tone calibration; nothing is deleted, and
% setting it back to "tone" restores the direct table instantly. If no
% swept sine data exists yet the direct tone table still applies. The
% choice is saved in the .esgc file. In the CalibrationGui this is the
% "Tone Lookup From Swept Sine" checkbox.
eng.set_configuration(ToneLutSource="swept_sine");
eng.set_configuration(ToneLutSource="tone");       % back to the direct table

% Equalization filter design (requires tone or swept sine calibration):
eng.design_filter();              % "auto": tone LUT, else swept sine
eng.design_filter("swept_sine");  % force the swept sine LUT

% Longer filter, 1/6-octave smoothing, correction capped at 20 dB, band limited:
eng.design_filter("swept_sine", NumCoefficients=257, SmoothingOctaves=1/6, ...
    MaxCorrectionDb=20, FrequencyRange=[500 32000]);

% Same measurement, filter for hardware running at a different rate. The LUT is
% rate independent; the taps are not. No adapter is needed for this.
eng.design_filter("swept_sine", SampleRate=100e3, FrequencyRange=[500 32000]);

% Verify the filter empirically: plays the sweep raw and through the filter,
% measures both, and reports how flat the equalized response came out.
r = eng.test_filter();            % result also stored in CalibrationData.filterTest
fprintf('ripple %.1f -> %.1f dB (passed: %d)\n', ...
    r.unfiltered.ripple_db, r.filtered.ripple_db, r.passed);

% Level reference for running the taps in hardware (e.g. an RPvds FIR), where
% nothing renormalizes after the filter:
r = eng.filter_level_reference(1);   % source: 1 V RMS white noise
fprintf('unity gain = %.1f dB SPL; scale taps by %.3g for %g dB SPL\n', ...
    r.unityGainSpl, r.scale, r.normativeValue);
```

See [Reference: Filter Design Options](#reference-filter-design-options) for the full option list.

`test_filter` deconvolves both responses against the *raw* chirp, so the second
measurement is the filter+speaker chain — the transfer function a calibrated stimulus
actually passes through. Options: `Duration`, `RepeatCount`, `TailDuration`, `NumPoints`,
and `RippleToleranceDb` (default 6), the peak-to-peak ripple of the equalized response at
or below which the test is reported passed. In `CalibrationGui` this runs from the
**Test Filter** button regardless of whether the filter was designed from the tone
table or the swept sine, and draws on the **Filter Test** tab — its own, because
the two conditions have to be on screen together for the result to mean
anything (`LiveMonitor.show_filter_test`).

### Running the filter in hardware — `filter_level_reference`

The taps carry only the *shape* of the correction: `design_filter` references the
target magnitude to 0 dB at its peak, and `StimType.apply_calibration` renormalizes
the filtered waveform before scaling it to the LUT voltage for the requested level.
A hardware chain that convolves the taps itself — an RPvds FIR component fed from a
noise source, say — has no renormalization step, so the filter's spectrum-dependent
insertion loss (up to the full correction span) would land directly on the output
level. `filter_level_reference` computes the accounting once, for a known source:

```matlab
r = eng.filter_level_reference(1);      % source: 1 V RMS spectrally white noise
r = eng.filter_level_reference(0.5);    % same, 0.5 V RMS
r = eng.filter_level_reference(x);      % source: the actual waveform, in volts
```

The returned struct anchors the hardware to the same tone-LUT-at-`ReferenceFrequency`
convention `apply_calibration` uses for `"filter"`-type (RMS-normalized) stimuli, so
no new acoustic assumption is introduced:

| Field | Meaning |
|-------|---------|
| `scale` | multiply the filtered signal — or the taps themselves, before loading them — by this, and unity hardware gain produces `NormativeValue` dB SPL. It places the filtered rms at `lutVoltage / √2`, the rms of the sine the LUT voltage is the peak of — where `apply_calibration` puts an rms-normalized stimulus |
| `unityGainSpl` | dB SPL the *unscaled* filtered source produces at unity hardware gain |
| `filteredRms` | RMS of the filtered source, in volts |
| `lutVoltage` | LUT voltage at `ReferenceFrequency` for `NormativeValue` dB SPL — the anchor used |
| `normativeValue`, `referenceFrequency` | the engine parameters the numbers are stated against |

With the scale applied, a hardware gain of `10^((level − NormativeValue)/20)` plays
the source at `level` dB SPL. A scalar source is treated as spectrally white, for
which the filtered RMS has the closed form `rms · ‖taps‖₂`; pass the actual waveform
whenever the source is shaped or band-limited before the FIR. Recompute after every
`design_filter` — the taps' norm changes with each design — and spot-check the result
with a microphone once per rig, as with any calibration constant. In `CalibrationGui`
the 1 V RMS white-noise figures appear as the **Unity-Gain Noise Level** readout and
on the status line after each design. Raises
`stimgen:calibration:Engine:noFilter` when no filter has been designed, and the usual
LUT errors when no tone or swept sine calibration exists to anchor to.

> ⚠️ **`scale` and `unityGainSpl` are the same correction — apply one, never both.**
> `unityGainSpl = NormativeValue − 20·log10(scale)`, so a hardware chain can anchor
> its gain stage either way: keep `NormativeValue` as the reference and multiply by
> `scale`, **or** use `unityGainSpl` as the reference and leave the gain at unity.
> Doing both applies the filter's insertion gain twice and plays everything
> `20·log10(scale)` dB off — see
> [Equalizer level applied twice in hardware](calibration_notes/equalizer_hardware_level_double_correction.md).

### Step 8 — Save

```matlab
eng.save('Rig3_earphone_2026-05-08.esgc');
```

### Step 9 — Read it back in words

`describe` states what a set of tables cannot: the settings they were measured
through, what each one covers, how each verification came out, and the `Notes`
written about the rig. With no output it prints to the command window; with one
it returns the same text as a string, for a log entry or a report.

```matlab
eng.describe                       % print it
txt = eng.describe();              % or take the text

% offline, on a file that came from another rig
stimgen.calibration.Engine.load('Rig3_earphone_2026-05-08.esgc').describe
```

It works on an engine with nothing measured yet — it then reports the settings
and says so — and a table, verification, filter or background that is missing
is named as missing rather than left out, so the report is the same shape
every time. `CalibrationGui` runs it from **File > Print Calibration
Summary**.

---

## Using Calibration Data In Experiments

Load the `.esgc` file and ask the engine what voltage to use for a given stimulus:

```matlab
eng = stimgen.calibration.Engine.load('Rig3_earphone_2026-05-08.esgc');

% Voltage needed to produce a 4 kHz tone at 70 dB SPL:
V = eng.compute_adjusted_voltage("tone", 4000, 70);

% Voltage for a 0.1 ms click at 80 dB SPL:
V = eng.compute_adjusted_voltage("click", 0.0001, 80);
```

A lookup outside the table's measured span is extrapolated (the table is interpolated with `makima`) and may be well off; the first such lookup per table logs a warning at verbosity 0, re-armed whenever `CalibrationData` changes. `calibrate_tones` and `calibrate_clicks` drop duplicate frequencies/durations (sorted ascending, with a warning) before measuring, since a repeated abscissa would leave a table that cannot be interpolated.

In practice, `stimgen.StimType.apply_calibration` calls this for you when a `.esgc` file is assigned to a stimulus generator — you do not need to call it manually during an experiment.

### What a LUT voltage means

A tone (or swept sine) table voltage is the **peak** of the sine that produces the table's level: `calibrate_tones` plays `ExcitationVoltage` times a unit-amplitude tone, measures the rms that comes back, and solves for the drive that gives `normative_db`. Scaling a waveform to that voltage therefore means different things for different normalizations:

- a peak-normalized (`"absmax"`) stimulus — `Tone`, `FMtone`, `SweptSine` — is scaled to it directly, and carries `V/√2` rms;
- an rms-normalized stimulus — `Noise`, `AMnoise`, `AttackModNoise`, `TORC`, `DMR`, and `SoundFile` with `LevelReference = "rms"` — is given that same sine's rms, `V · Engine.LutRmsPerVolt` = `V/√2`.

So a tone and a noise at the same `SoundLevel` play at the same rms dB SPL on a flat channel. Until this was fixed, rms-normalized stimuli were scaled to `V` itself and played 3.01 dB above their `SoundLevel`; on the simulated rig in `tests/LevelConventionTest.m` the same 1 kHz sine read +3.04 dB as an rms-referenced `SoundFile` and +0.03 dB as a `Tone`. `filter_level_reference` follows the same rule, so hardware and software agree. Click tables are a separate, peak-equivalent convention (dB peSPL; see *Calibrate Clicks* above), untouched by this.

---

## Watching A Run

The engine does not draw. With `ShowLivePlots=true` it broadcasts a `LiveUpdate`
event for every measurement, carrying a
[`stimgen.calibration.LiveUpdate`](../+stimgen/+calibration/LiveUpdate.m) payload: the
waveform just acquired, the span of it that was measured, the partial lookup table, and
the scalar metrics for that point.

Progress is published separately and always, live plots or not: the observable
`eng.RunProgress` struct (`stage`, `phase`, `index`/`total` point, `repeat`/`repeatTotal`
pass, `fraction` of the run done) is updated per measurement by every sweep and test, so a
host can show "Tone 12/40" without paying for the plots. `CalibrationGui` appends it to its
status line:

```matlab
addlistener(eng, 'RunProgress', 'PostSet', @(~,~) disp(eng.RunProgress));
```

`stimgen.calibration.LiveMonitor` renders that stream into the waveform and spectrum
panels and the transfer curve as it fills in:

```matlab
eng.set_configuration(ShowLivePlots=true);
mon = stimgen.calibration.LiveMonitor(eng);   % opens its own window
eng.calibrate_tones();
```

A host GUI supplies its own axes instead, which is how `stimgen.calibration.CalibrationGui`
shows a run beside the controls driving it:

```matlab
mon = stimgen.calibration.LiveMonitor(eng, Axes=[axSignal axSpectrum axTransfer]);
```

The lookup tables, the background analysis and the delay probe are one family
of views. With three axes they share the third one and each clears the last on
its way in — one panel, one measurement at a time. Pass **five** to give the
background and the delay probe their own, and a redraw of the sweep leaves
those two standing:

```matlab
mon = stimgen.calibration.LiveMonitor(eng, ...
    Axes=[axSignal axSpectrum axTransfer axBackground axLatency]);
```

Pass a **struct** to give each stimulus a panel as well, and optionally the
detail axes drawn under it:

```matlab
mon = stimgen.calibration.LiveMonitor(eng, Axes=struct( ...
    signal=axSignal, spectrum=axSpectrum, ...
    tone=axTone,   tone_detail=axToneSnr, ...
    click=axClick, click_detail=axClickSnr, ...
    swept_sine=axSwept, swept_detail=axFlatness, swept_impulse=axImpulse, ...
    filter_test=axFilter, filter_detail=axFilterDev, ...
    background=axBackground, latency=axLatency));
```

That is what lets a host keep every measurement on screen at once;
`CalibrationGui` puts each on a tab. A field left out is treated as absent
rather than as an error, so a host may take a stimulus panel without its
detail axes. Whichever form is used, each view clears only what it must: with
separate axes, only its own objects.

Which panel a run draws on comes from `LiveMonitor.stage_panel(stage)`, which
is public so a host can agree with it — a GUI that raises a tab before starting
a run picks it from there rather than from a list of its own. A lookup-table
test lands on the panel of the table it verifies. The filter test verifies no
table and draws two curves of one quantity, so it has a panel of its own
(`filter_test`); a host that names none for it gets the tone panel, as it did
before the panel existed.

Outside a run, `mon.show_engine_state(eng)` redraws the response panels,
`mon.show_calibration(eng)` draws the committed lookup tables,
`mon.show_background(eng)` the stored noise analysis, and `mon.show_latency(d)`
a delay probe's diagnostics (`mon.show_latency()` draws its not-measured
placeholder). They may be called in any order — each clears only its own
panel, so none of them can undo another.

`show_calibration` follows the axes it was given. Where the stimuli share one
panel it overlays all three tables on it, as it always has; where each has its
own it draws one plot per stimulus and fills the detail axes under them from
the committed tables — per-frequency distortion and SNR for tones, the same
against duration for clicks, and for a swept sine the deconvolved magnitude
deviation, the group delay and the impulse response with its arrival and first
reflection marked.

`mon.show_filter_test(eng)` is the same idea for the equalizer's verification,
and the reason that panel exists: a filter test measures one quantity twice —
the rig, and the rig through the filter — so what the run leaves on screen is
the second of two measurements whose *difference* was the point. It draws both
conditions in dB SPL, and, given a `filter_detail` axes, each one's deviation
from its own band mean under them with the ripple tolerance shaded across it.
The verdict is the panel title. On a host that gave the filter test no panel of
its own it shares a stimulus panel, and there it declines to draw its
not-run placeholder rather than blanking a lookup table to report a test nobody
has run.

### Waveform resolution

Time-domain traces are decimated to a min/max envelope of at most `MaxPoints`
blocks, so a redraw costs the same on a record of ten thousand samples as on one
of a million. Every block's peak survives, so clipping and transients still read
correctly; the shape within a block does not.

```matlab
mon.DecimateWaveforms = false;   % every sample, for a zoomed-in look
mon.MaxPoints = 8000;            % or just more blocks
```

### Spectrum units

`mon.SpectrumUnits` selects what the spectrum panel's y-axis measures. Anything
in `LiveMonitor.SpectrumUnitList` is accepted; anything else is rejected at
assignment rather than at draw time:

```matlab
mon.SpectrumUnits = "V";   % "dB SPL" (default), "dB SPL/Hz", "Pa", "V",
                           % "dBV", "V/sqrt(Hz)", "dB re peak"
```

dB SPL is the calibration's own scale. The electrical units read the microphone
signal as the input stage sees it, which is what separates a quiet room from an
overloaded preamp — in dB SPL those look the same. The per-Hz densities are the
comparable form for a noise floor, since a per-bin level depends on the analysis
window and a density does not. `dB re peak` drops the calibration entirely and
shows shape alone, which is all a rig without a measured reference can be judged
on.

The measurement is held in volts and converted at draw time, so changing units
redraws the record already on screen, ghost included, without re-acquiring
anything. The dB units are drawn on a linear axis and the linear units on a log
one: a spectrum spans tens of dB in any unit, and a linear volts axis shows the
fundamental and nothing else.

### Weighting overlays

`mon.Weightings` overlays the standard frequency weightings on the transfer
panel — any combination of `"A"`, `"B"`, `"C"` and `"D"`, empty for none:

```matlab
mon.Weightings = ["A" "C"];   % live sweep, lookup tables and background view alike
```

A weighting is a relative curve — 0 dB at 1 kHz by definition — so each is
offset to pass through the measured level at 1 kHz, and the legend carries that
offset. The vertical distance between curve and measurement is then the thing
the overlay is for: how much of the response the ear discards. Where 1 kHz falls
outside the measured span, the nearest measured frequency anchors it instead.

Each curve is drawn only across the span of the data it is anchored to and is
clipped to that data's level range, so it can never rescale the axis — an
unclipped A-weighting reaches -50 dB by 20 Hz and would flatten every measured
curve on the panel. A click sweep is plotted against duration rather than
frequency and carries no overlay.

The curves come from `stimgen.util.weighting_db(f, type)`, evaluated from the
pole/zero forms in IEC 61672-1 (A, C) and IEC 60651 (B, D) and normalized to
0 dB at 1 kHz. It also accepts `"Z"` (flat), and it is the same function the
background analysis weights its band levels with, so the overlay and the
reported dB(A) cannot disagree.

Nothing obliges you to plot. The event is a plain data stream, so a host application can
listen to it to log progress, drive a progress bar, or forward it over a network:

```matlab
addlistener(eng, 'LiveUpdate', @(~, d) fprintf('%s %d/%d — %.0f%%\n', ...
    d.Stage, d.Index, d.Total, 100 * d.Progress));
```

A listener that throws is logged and skipped rather than allowed to abort the sweep: a
plotting bug must not discard a measurement that took minutes to acquire.

The engine's old drawing entry points (`plot_signal`, `plot_spectrum`, `plot_transfer`,
`plot_reset`) have been removed; use a `LiveMonitor`, and its `show_engine_state` to draw
the engine's last record outside a run.

---

## Reference: Engine Parameters

| Parameter | Default | Meaning |
|---|---|---|
| `MicSensitivity` | 1 V/Pa | Updated by `calibrate_reference`; can also be set manually if known. The default is a placeholder, not a sensitivity: `MicSensitivityKnown` (read-only, saved in the `.esgc`) is false until `calibrate_reference` measures one, `set_configuration` is given a different value, or a calibration where it was known is restored. A file written before the flag existed counts as known unless its sensitivity is exactly the 1 V/Pa default. `known_mic_sensitivity()` returns the sensitivity, or `NaN` when it is not known; `SpotCheck` reads levels through it |
| `ReferenceLevel` | 94 dB | SPL produced by your calibrator. Read only by `calibrate_reference`; it is not an offset in the dB SPL scale (see [above](#where-referencelevel-enters--and-where-it-must-not)) |
| `ReferenceFrequency` | 1000 Hz | Frequency used by your calibrator |
| `NormativeValue` | 80 dB | Target SPL the next sweep solves its voltage column for. Each table records the value it was built at as `normative_db`, and `compute_adjusted_voltage` scales from that, so changing this after a sweep moves only the next sweep (and the default levels the tests and refinement run at) |
| `ExcitationVoltage` | 1 V | Amplitude of signals played during calibration sweeps |
| `MaxOutputVoltage` | 10 V | Output ceiling of the rig. Sets the full scale the clipping test is judged against, and the line above which a required drive voltage is unreachable — lowered to the adapter's `full_scale()` when that is smaller (1 on a sound card). Response headroom uses the adapter's `input_range()` instead, and this only when the adapter reports none |
| `AdcGain` | 0 dB | dB of gain on the input stage, **recorded only**. Nothing reads it: the measurement was taken through that gain, so it is already inside every voltage and level in the tables, and applying it again would double-count it. It is here so a saved calibration states the rig settings it was made at, which is the one thing the tables cannot be checked against afterwards. Entered in the GUI under Options > Hardware and Analysis Settings. Saved in the `.esgc` file |
| `DacAttenuation` | 0 dB | dB of attenuation on the output stage, on exactly the same terms as `AdcGain`: recorded, never applied. Saved in the `.esgc` file |
| `AcCoupleResponse` | false | Zero-phase high-pass each acquired record before analyzing it, so an input DC offset or slow baseline drift does not inflate levels, bias burst alignment, or leak into the lowest spectrum bins. Applies to every acquisition path. Saved in the `.esgc` file |
| `AcCoupleFrequency` | 20 Hz | Corner of that high-pass. Put it well below the lowest frequency being calibrated — the response is about 3 dB down at the corner itself. Saved in the `.esgc` file |
| `AmbientTemperature` | 20 °C | Air temperature of the test space. Sets the dependent `SpeedOfSound` (`331.3*sqrt(1+T/273.15)`, 343.2 m/s at the default), which is the speed every distance derived from a time of flight uses: the air path of a conduction delay, and each reflection's `path_difference_m` in a swept-sine analysis. No level, delay or arrival time depends on it. About 0.6 m/s per degree, so 5 °C is 1% of a distance. Saved in the `.esgc` file. Celsius here and everywhere it is entered or shown, `CalibrationGui` included |
| `SpectralWindow` | `"auto"` | Analysis window every spectral estimator applies. `"auto"` leaves each with its own — flat top where a level is read, Hann where a floor is averaged — and is the behavior these settings were added underneath. `"flattop"`, `"hann"`, `"hamming"`, `"blackman"`, `"blackmanharris"` or `"rectangular"` applies one everywhere. Saved in the `.esgc` file. See [Spectral Analysis Settings](#spectral-analysis-settings) |
| `SpectralFftLength` | 0 | Transform length those estimators run over. 0 leaves each with the next power of two at or above its record; a nonzero value raises that and never lowers it, so it can only zero-pad. Saved in the `.esgc` file |
| `Notes` | `""` | Free text about this calibration in the operator's own words — the speaker, the microphone, the placement, whatever the tables cannot state for themselves. Never parsed and never read into a calculation. Saved in the `.esgc` file, restored with it, kept by `reset_calibration`, and printed at the top of `describe`. Entered in the GUI's Notes box |
| `ShowLivePlots` | false | Broadcast a `LiveUpdate` event per measurement during sweeps |
| `ToneLutSource` | `"tone"` | Which LUT serves `"tone"` lookups (and the `"filter"`/`"noise"` lookups anchored to them): the direct tone table, or `"swept_sine"` to override it with the swept sine calibration whenever swept sine data exists. A redirect in force is announced in red at verbosity 0 the first time a lookup resolves through it, and again after any change of source — the substitution is invisible in the stimulus and in the recording, so the log is the only place it can be seen. Saved in the `.esgc` file |

These are all `SetAccess = protected` — they are readable from anywhere but can only
be written through `eng.set_configuration(Name=value)`, which is what runs their
validators. Direct assignment (`eng.MicSensitivity = 0.05`) raises
`MATLAB:class:SetProhibited`. The same applies to `eng.Adapter`, which is attached or
detached with `eng.set_adapter(adapter)` / `eng.set_adapter([])`, and to
`CalibrationData`/`CalibrationTimestamp`, which are restored with `eng.restore(s)` and
otherwise written only by the calibration runs themselves.

---

## Reference: CalibrationData Structure

`eng.CalibrationData` is empty (`[]`) until a successful run completes. After a run it is a struct with these fields:

| Field | Populated by | Contents |
|---|---|---|
| `tone` | `calibrate_tones` | frequency, measurement, spl_db, voltage (Nx1); normative_db; burst_duration, gap_duration; metrics sub-struct |
| `click` | `calibrate_clicks` | duration, measurement, spl_db, voltage (Nx1); normative_db; metrics sub-struct |
| `swept_sine` | `calibrate_swept_sine` | frequency, measurement, spl_db, voltage (Nx1); normative_db; metrics sub-struct |
| `filter` | `design_filter` | `digitalFilter` object, or `[]` |
| `filterGrpDelay` | `design_filter` | filter group delay in samples (0 until filter is designed) |
| `filterSource` | `design_filter` | `"tone"` or `"swept_sine"` — which LUT the filter was designed from |
| `filterDesign` | `design_filter` | struct recording the options the filter was designed with, plus `correctionDb` (the correction span of the specification), `realizedCorrectionDb` (the span the taps realize on the same grid), `fitErrorDb` (the worst departure between the two), `sampleRate` and `designedOn` |
| `toneTest` | `test_tones` | struct recording the tone-LUT verification run: the `frequency`-by-`level_db` grid, `lut_source`, `drive_voltage`, `measured_spl_db`, `error_db`, `sd_db`, `snr_db`, `thd_db`, the `tested`/`reliable`/`clipping`/`extrapolated` masks, summary statistics (`max_abs_error_db`, `rms_error_db`, `bias_db`, per-level and per-frequency breakdowns, `worst`), `skipped`, the criteria applied, `passed`, and `testedOn` |
| `clickTest` | `test_clicks` | struct recording the click-LUT verification run: the `duration`-by-`level_db` grid, `drive_voltage`, `measured_spl_db`, `error_db`, `sd_db`, `snr_db`, the `tested`/`reliable`/`clipping`/`extrapolated` masks, summary statistics (`max_abs_error_db`, `rms_error_db`, `bias_db`, per-level and per-duration breakdowns, `worst`), `skipped`, the criteria applied, `passed`, and `testedOn` |
| `filterTest` | `test_filter` | struct recording the verification run: sampled `frequency`, `band`, `unfiltered`/`filtered` levels and flatness statistics (`ripple_db`, `flatness_std_db`), the improvement, `passed`, and `testedOn` |
| `shapedFilter` | `fit_shaped_filter` | struct recording a closed-loop fit of an FIR to a low-pass, high-pass or band-pass target: `filter`, `grpDelay`, `target`, `design` (taps, band, `sampleRate`, tolerances and protection limits) and `fit` (measured speaker and achieved responses, error, `passed`, `stopReason`, `limitsHit`). Independent of `filter`; see [stimgen_FilterShaper.md](stimgen_FilterShaper.md) |
| `background` | `measure_background` | struct recording a silent capture: `spl_db`/`spl_dba` and the per-record `repeat_spl_db` with its `sd_db`/`range_db`/`stable` verdict; `bands` (frequency, `level_db`, `level_dba`, `snr_at_normative_db`, `edges`, `fraction`) and a finer `spectrum` for redrawing; `peaks` (frequency, `level_db`, `prominence_db`) and `mains`; `worst_band`; acquisition health (`rms_v`, `peak_v`, `crest_factor_db`, `dc_offset_v`, `headroom_db`, `clipping`, `distinct_levels`); the scale it is on (`reference_level_db`, `mic_sensitivity`, `normative_value_db`, `headroom_to_normative_db`); `flags`, and `measuredOn` |

`normative_db` is the level (dB SPL; dB peSPL for `click`) the `voltage` column produces — the engine's `NormativeValue` when the sweep committed the table. `compute_adjusted_voltage` scales a stored voltage from it (`v = voltage * 10^((level - normative_db)/20)`), never from the live `NormativeValue`, and `refine_*` refines at it by default. `Engine.lut_normative_db(table, fallback)` reads it. Files before `.esgc` schema version 3 have no such field: `Engine.restore` (behind both `Engine.load` and `StimCalibration.loadobj`) stamps each of their tables with the `NormativeValue` saved in the same file, which is what built them, so they play exactly as before.

After `refine_tones`/`refine_clicks` has run, the refined table (`tone`, `click` or `swept_sine`) also carries a `refinement` sub-struct: `lut_source`, `level_db`, the per-pass `iterations` record (`max_abs_error_db`, `rms_error_db`, `bias_db`, `n_reliable`, `n_corrected`, `max_correction_db`), `initial_`/`final_max_abs_error_db`, `n_unreliable`, `converged`, the criteria applied, and `refinedOn`. The next sweep of that table replaces both together.

A sweep that is cancelled or fails leaves the table it would have replaced exactly as it was. A sweep that completes replaces the table and removes what was derived from the old one: `toneTest` when its `lut_source` names the table, `clickTest` for a click sweep, and the equalizer (`filter` back to `[]`, `filterGrpDelay` to 0, `filterSource`, `filterDesign` and `filterTest` removed) when `filterSource` names it. Removing the filter is logged; run `design_filter` again against the new table.

The `metrics` sub-struct in `tone` and `swept_sine` contains per-frequency diagnostics: `noise_floor_db`, `snr_db`, `thd_db`, `h2_db`, `h3_db`, `repeatability`, and `clipping_headroom`. For `swept_sine`, the distortion fields are broadband scalars rather than per-frequency vectors: `estimate_sweep_harmonics_` time-gates the harmonic impulses that the log sweep places ahead of the linear impulse response, and `thd_db`, `thd_percent`, `h2_db` and `h3_db` are the band-median levels re the fundamental (`NaN` for an order that sits within 6 dB of the measurement floor). The per-order curves against excitation frequency are in `metrics.harmonics`. Swept-sine levels are derived from the deconvolved transfer function, not from the response spectrum — see `stimgen_SweptSineCalibration.md`. The `click` table's `metrics` carry `noise_floor_db`, `snr_db`, `repeatability` and `clipping_headroom` but no distortion: a click is an impulse, with no fundamental for a THD or harmonic to be referred to. A click's `snr_db` (in the table and in `clickTest`) is the response peak over the peak its record's own noise would reach, the noise being read from the silence recorded before the click was played (`Engine.click_snr_`): about 0 dB for a record of noise, so the 10 dB floor of `test_clicks` and `refine_clicks` asks for a peak three times the noise's. A file saved before this holds the earlier figure, the 95th percentile of the response spectrum over its median, which measured spectral shape and left clean short clicks below the floor. Files saved before this carry a `thd_db` (and NaN `h2_db`/`h3_db`) on the click table and `clickTest`; they load unchanged, and neither `describe` nor the Clicks tab shows them.

---

## Reference: Filter Design Options

`design_filter` builds the equalizer in these steps:

1. Pick the LUT (`source`), keep the in-band points, and convert the voltage column to dB.
2. Resample it onto a dense design grid — `GridPoints` points spread over `FrequencyRange` on a `FrequencyScale` axis, joined by `Interpolation`.
3. Optionally smooth the target with a `SmoothingOctaves`-wide fractional-octave window.
4. Reference the peak to 0 dB and clamp the result at `MaxCorrectionDb` below it.
5. Fit an `NumCoefficients`-tap linear-phase FIR to that target with `DesignMethod`, hold it flat from DC to the low edge and from the high edge to Nyquist, and store the filter with its group delay.

Only the *shape* of the response matters: `stimgen.StimType.apply_calibration` renormalizes the filtered waveform before scaling it to the LUT voltage for the requested level.

| Option | Default | Meaning |
|---|---|---|
| `source` | `"auto"` | `"auto"` prefers the tone LUT and falls back to swept sine; `"tone"` or `"swept_sine"` forces one |
| `NumCoefficients` | `0` (auto) | Filter length in taps. Auto derives it from the number of LUT points. Always forced odd — an odd-order (even tap count) linear-phase FIR is silently pinned to zero gain at Nyquist |
| `DesignMethod` | `"freqsamp"` | `"freqsamp"` (frequency sampling) or `"ls"` (least squares). `"ls"` tracks the target more tightly at a given length but rings more at sharp transitions |
| `Interpolation` | `"pchip"` | `"pchip"`, `"linear"`, `"spline"`, or `"makima"`. `"pchip"` will not overshoot between measured points; `"spline"` is smoother but can |
| `FrequencyScale` | `"log"` | Axis the grid and interpolation use. Log spends resolution where transducers actually vary |
| `AmplitudeScale` | `"db"` | Axis the interpolation and smoothing operate on. Linear amplitude lets the loud end of the LUT dominate the fitted shape |
| `GridPoints` | `0` (auto) | Design grid resolution; auto scales it with the filter length |
| `SmoothingOctaves` | `0` | Fractional-octave smoothing width, e.g. `1/3`. Keeps measurement noise and single-point notches out of the filter |
| `MaxCorrectionDb` | `Inf` | Maximum correction depth in dB below the peak of the target. Caps how much of a short filter a deep notch can claim |
| `FrequencyRange` | LUT span | `[lo hi]` Hz to equalize. The target is held flat at the edge value outside it |
| `SampleRate` | `0` (adapter) | Rate in Hz the filter will be run at. Set it to design for hardware other than the attached adapter, or with no adapter at all — see [Changing The Design Sample Rate](#changing-the-design-sample-rate) |
| `ShowResponse` | `true` | Open the design in `fvtool`, replacing the window from the previous design |

Results are recorded in `CalibrationData.filterDesign`, so a saved `.esgc` says how its filter was made — including `correctionDb`, the correction span the design asked for, `realizedCorrectionDb`, the span the taps realize, and `fitErrorDb`, the worst departure between specification and taps. A filter too short for its specification realizes only part of it (the default length is the number of table points); a departure above 3 dB is logged and shown in the status line. Raise `NumCoefficients` when that happens.

A redesign removes `CalibrationData.filterTest`: that record described the previous filter, so the new one reads as untested until `test_filter` is run again.

### Changing The Design Sample Rate

An FIR's coefficients are defined in cycles per *sample*, not in Hz. Running a tap set at a different rate than it was fitted for rescales its entire response by the rate ratio: a filter designed at 200 kHz, run at 100 kHz, applies its 20 kHz correction at 10 kHz. Being below the lower Nyquist does not help — that only makes the band representable, not correctly equalized. Both `test_filter` and `apply_calibration` refuse a mismatch (`stimgen:util:filterRateMismatch`); see [Rate Checking](#rate-checking) for what the check does and does not cover.

The measurement itself is not rate bound. The `tone` and `swept_sine` LUTs hold frequency in Hz against voltage, which is a property of the transducer, so **the same calibration can be re-fitted for any rate without re-measuring anything**:

```matlab
eng = stimgen.calibration.Engine.load('Rig3_earphone.esgc');   % measured at 200 kHz
eng.design_filter("swept_sine", SampleRate=100e3);             % filter for the 100 kHz rig
eng.save('Rig3_earphone_100k.esgc');
```

Two consequences of the lower rate: the equalized band is clipped to the new Nyquist (LUT points at or above it are dropped and the target holds flat at the last kept value), and `filterGrpDelay` is the same number of *samples* but twice the duration in seconds. Alignment is unaffected — `filter_aligned` works in samples.

One thing re-fitting cannot recover: the LUT was measured through the output path at its original rate, so any rate-dependent behaviour of the DAC's reconstruction filtering is baked into it. `test_filter`, run on hardware at the new rate, is what settles whether that matters.

In `CalibrationGui` this is the last field of the Filter Design dialog; the Sample Rate line turns red and names the design rate whenever a loaded filter does not match the attached adapter.

#### Rate Checking

`stimgen.util.assert_filter_rate` runs before any equalization — from `StimType.apply_calibration` and `SoundFile.apply_calibration` — and raises `stimgen:util:filterRateMismatch` rather than filtering at the wrong rate. `test_filter` refuses the same case with `stimgen:calibration:Engine:filterRateMismatch`, which is separate because there the mismatch is between the filter and the *adapter*, not the stimulus.

The design rate is read from `CalibrationData.filterDesign.sampleRate`, falling back to the filter's own `SampleRate`. A filter carrying neither — designed with normalized frequencies, before either was recorded — cannot be checked; it is allowed through with a log warning, since refusing it would reject the calibration rather than the mistake. Redesign such a filter to make it checkable.

A failed check also clears `Signal`. Assigning `Fs` recomputes the waveform under a `PostSet` listener, and MATLAB downgrades an error raised inside a listener to a warning — so the throw alone would leave a stale, unequalized waveform behind, and `StimPlayer` regenerates only when `Signal` is empty. Clearing it means the error is re-raised at play time, where it reaches the user.

### How The Filter Is Applied

`stimgen.StimType.apply_calibration` and `stimgen.SoundFile.apply_calibration` both check the filter's design rate against the stimulus `Fs` (see [Rate Checking](#rate-checking)) and then equalize through `stimgen.util.filter_aligned(Hd, x, gd)`, which appends `gd` zeros to the signal, filters, and drops the first `gd` output samples. The result is the same length as the input and aligned with it sample for sample, so equalization does not move a stimulus in time or shorten it. Gating runs after calibration, so the ramp lands on the samples it was meant for.

Filter length is therefore a free choice acoustically, but not a free choice in latency: a linear-phase FIR cannot be aligned in real time, only after the fact. `filterGrpDelay` is `(NumCoefficients-1)/2` samples — 128 samples (1.3 ms at 97.6 kHz) for a 257-tap design — and that is how much of the filter's output has to exist before the aligned signal can start. This is not an issue for stimuli generated ahead of playback, which is how stimgen works, but it is the reason a filter is not free to make arbitrarily long.

Three notes on behaviour:

- The LUT is resampled onto a dense grid before fitting, rather than being handed to `designfilt` point by point as in earlier versions. Filters designed now differ slightly from filters designed before, most visibly where the measured points are sparse.
- `DesignMethod="ls"` solves a system that is rank deficient by exactly one for every Type I arbitrary-magnitude FIR — on a four-point specification as readily as on a thousand-point one. `designfilt` keeps that warning to itself (it reaches `lastwarn` but is never displayed), and the minimum-norm result it returns is the intended design, so nothing needs doing about it.
- Equalized stimuli generated before this change were delayed by `filterGrpDelay` samples relative to their gate, and lost the last `filterGrpDelay` samples of their content, because the alignment step removed the wrong window. Anything comparing old and new recordings of the same protocol should expect that shift — at the previous auto filter length it was ~24 samples (0.25 ms at 97.6 kHz).

---

## Reference: Package Components

Source: `+stimgen/+calibration/`

- `Engine.m` — calibration orchestration, result storage, save/load, voltage lookup, and the `describe` report (see [Step 9](#step-9--read-it-back-in-words)).
- `HwAdapter.m` — abstract base class defining the adapter contract (`sample_rate`, `play_and_record`, plus the concrete `record`, `full_scale` and `input_range`).
- `WindowsSoundCardAdapter.m` — concrete adapter using Windows Audio Toolbox (`audioPlayerRecorder`). It logs a dropout (the device's underrun or overrun count during an acquisition) and keeps the counts of the last one in `LastDropout`; repeat an acquisition that reports one.
- `LiveUpdate.m` — immutable payload broadcast per measurement by the `LiveUpdate` event.
- `SpectralOptions.m` — value object resolving the analysis window and transform length every spectral estimator here uses; see [Spectral Analysis Settings](#spectral-analysis-settings).
- `@LiveMonitor/` — renderer for that stream; owns its own window or attaches to a host's axes, one panel per stimulus where the host supplies them. Also draws the off-run views: `show_calibration` (the lookup tables and, given detail axes, the per-stimulus quality plots under them), `show_filter_test` (the equalizer verification, both conditions at once) and `show_background` (a background capture).
- `TargetShape.m`, `@FilterShaper/` — the optional shaped equalizer: a low-pass, high-pass or band-pass target, and the window (Tools > Filter Shaper...) that runs `Engine.fit_shaped_filter` against it. See [stimgen_FilterShaper.md](stimgen_FilterShaper.md).
- `@CalibrationGui/` — interactive GUI wrapper around all engine operations; `SettingsDialog.m` is the modal window its three Options dialogs are built on.
- `@Engine/background_report.m`, `conduction_delay_report.m` (and their `_summary` one-liners) — the text the GUI shows for a background capture or a delay probe, static so a script gets the same words.

From `+stimgen/+util/`:

- `weighting_db.m` — A/B/C/D/Z frequency weighting in dB, used by both the transfer-panel [overlays](#weighting-overlays) and the background analysis's band and broadband dB(A).

Host-supplied adapters for lab hardware (TDT and similar) live outside this package; a host
application implements its own `HwAdapter` subclass to wrap its device interfaces.

---

## Schema 4 And Calibration Batches

### `.esgc` schema version 4

`Engine.to_struct` writes `version = 4` (`Engine.SchemaVersion`). Three measurement-intrinsic fields are added and
nothing else changes:

| Field | Meaning |
| --- | --- |
| `MeasurementSampleRate` | Adapter rate (Hz) when tone, click or swept-sine data was committed; `NaN` if none |
| `MeasuredWith` | `stimgen.util.version_info()` record of the code that measured; `[]` if unknown |
| `MicSensitivitySource` | `"calibrator"` (`calibrate_reference`), `"manual"` (`set_configuration`), or `"unknown"` |

No identity (ID, operator, checksum) is stored in the file; that lives in a batch manifest. Loader policy:
versions 1 to 3 load as before with the three fields at their defaults; a non-numeric `version` is `badVersion`; a
version above the current one loads with a red log warning (unknown fields are ignored and saving drops them) and
`LoadedSchemaVersion` reports the number. `StimCalibration` exposes the new fields read-only.
`HwAdapter.describe_device()` returns `Class` and `SampleRateHz` (`WindowsSoundCardAdapter` adds `Device` and
`InputChannel`).

### `.esgc` schema version 5

`Engine.SchemaVersion` is 5. The one change is additive: `CalibrationData` may carry `shapedFilter`, the record of
an `Engine.fit_shaped_filter` run. Files of version 4 and earlier load unchanged and simply have no such filter.

### Batches

`stimgen.calibration.Batch` keeps several calibrations (one per location of an arena) in one folder: a JSON manifest
(`calibration_batch.json`), write-once `.esgc` files in `calibrations/`, earlier manifests in `manifest_history/`, and
sidecar verification evidence in `verification/`. Each calibration is a record with its own ID, a state
(`InProgress`, `MeasurementComplete`, `VerificationPending`, `Verified`, `Failed`, `Superseded`) and history; only a
`Verified` record can be `select`ed. Recalibrating makes a new record; nothing is overwritten. Arena coordinates
follow the laboratory convention: origin at a named corner, X and Y along the walls, Z up from the floor.

```matlab
arena = stimgen.calibration.Arena(Name="Arena A", OriginCorner="corner by the door", ...
    XAxisAlong="the door wall", YAxisAlong="the adjoining wall", Units="cm");
b = stimgen.calibration.Batch.create(folder, Name="Dec 2026", Operator="jdoe", Arena=arena);
loc  = b.add_location("centre", Position=[40 40 12]);
sess = b.start_calibration(loc.LocationId, Adapter=adapter, Equipment=equipment);
sess.Engine.calibrate_reference();  sess.Engine.calibrate_tones(freqs, 3);
rec = sess.complete();                          % saves, hashes, records the .esgc
b.begin_verification(rec.CalibrationId);
b.verify(rec.CalibrationId, Outcome="passed", Method="Engine.test_tones");
sel = b.select(rec.CalibrationId, Target=stimgen.calibration.TargetHardware(SampleRateHz=48000));
sel.Warnings    % check_compatibility: speaker, channel, amplifier, gain, sample rate; nothing blocks
```

`Batch.load(folder, Verify="files", Recover=false)` reports a missing or changed file instead of refusing to open;
`select` refuses a changed file unless `AllowChecksumMismatch` is set. `verify(Outcome="passed")` needs the record's file as well: a missing file is `fileMissing` and a changed one `checksumMismatch` unless `AllowChecksumMismatch` is set, because a pass supersedes the location's earlier `Verified` record. `sess.complete()` needs a lookup table and a measured microphone sensitivity (`noMicSensitivity`), and refuses a table swept on another sensitivity than the session's (`staleTables`: sweep again after the reference). A relative batch folder is made absolute when the batch is created or opened. An equipment `gainDb` is a number: numeric text is converted, anything else is `badEquipmentValue`. A manifest write is atomic and checks the
revision on disk (`conflict`). `CalibrationSession` is headless here; `open_gui` raises
`stimgen:calibration:CalibrationSession:guiNotAvailable`. `stimgen.util.version_info()` reads the git commit from a
clone, a submodule gitlink or a linked worktree (or `stimgen_version.json`) without running git.

## Related Documentation

- [stimgen_CalibrationGui.md](stimgen_CalibrationGui.md) — GUI reference, protocol compatibility requirements, and error troubleshooting
- [stimgen_SweptSineCalibration.md](stimgen_SweptSineCalibration.md) — swept-sine calibration details
- [stimgen_StimType.md](stimgen_StimType.md) — how calibration is applied during stimulus generation
