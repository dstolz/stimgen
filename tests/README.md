# stimgen tests

Class-based `matlab.unittest` tests for the parts of stimgen that need no audio
device and no hardware: the level scale and the LUT level convention, frequency
weighting, band arithmetic and sound level meter; Noise band edges; stimulus
serialization and the variant system; ongoing backgrounds and the stimuli
embedded in them; logging through a host sink; the tooltip
catalog; recent-file lists; and the calibration engine against the simulated rig
in `documentation/tools/SimRigAdapter.m`. A smoke test also builds both GUIs
offline and drives what needs no device or modal dialog.

## Running

From the repository root (the folder that contains `+stimgen`):

```matlab
addpath(pwd)                 % the ROOT, never +stimgen itself
results = runtests('tests');
table(results)
```

One file, or one test in it:

```matlab
runtests('tests/AcousticsTest.m')
runtests('tests/StimTypeTest.m', 'ProcedureName', 'cartesianCombinationTable')
```

Each test class also puts the root on the path for its own run (and
`documentation/tools` for the engine tests), so the tests do not depend on the
caller's path beyond finding `tests/` itself. Requires the Signal Processing
Toolbox; the Audio Toolbox is not needed.

After editing a classdef, `clear classes` before re-running, or MATLAB keeps
testing the cached definition.

## CI

`.github/workflows/tests.yml` runs the same suite on every push to `main` and
every pull request, through `matlab-actions/setup-matlab` and
`matlab-actions/run-tests`.

## Files

| File | Covers |
| --- | --- |
| `AcousticsTest.m` | `weighting_db` against IEC 61672-1, `volts_to_spl`/`spl_to_pressure`, `sound_levels` of a 1 Pa sine (93.98 dB SPL), `band_levels` on a flat PSD |
| `StimTypeTest.m` | `StimType.list`, `toStruct`/`fromStruct` for every listed class (and a `SoundFile` with a generated wav), Cartesian and Pairwise combination tables, `active_variant_values` not advancing the selection, a pinned `copy()` (Play All, CombinationViewer, capture) leaving its source's combination and selection order alone, `generation_record` describing the waveform on hand without selecting, `hold_updates` suspending regeneration, `fromStruct` generating once (a restored variant stimulus sits on combination 1; one that cannot be generated is still returned, with one critical log line) |
| `DMRTest.m` | `stimgen.DMR`: paper defaults and carrier grid, same seed → same waveform (and cached = fresh), the global random stream untouched, the interpolant against a reference kernel and against `interp1` on this release, trajectories in range and Φ = 2π∫Fm against `integral`, envelope bounds and variance (M²/8; ripple noise M²/12 or M²/8.61 by `ErfScaling`), the waveform rebuilt from `generation_record` alone, the gate, `Seed` as the variant axis, independence of the draws, what invalidates the synthesis cache, struct round trip, `export_envelope` writing the envelope a pinned stimulus reports and leaving its source alone, and the numbers seed 1 produces under `GeneratorVersion` 2 (the draw contract, pinned), and `envelope_from_record` / `trajectory_from_record` giving exactly what the object reports, after a MAT round trip too. Prints `DMRCHECK` / `DMRTIMING` / `DMRGOLD` lines for the log |
| `TORCTest.m` | `stimgen.TORC`'s generation record: the ripple rates, densities, phases, amplitude, period and carriers that made the waveform, one row per method I variant; `envelope_from_record` giving exactly what `dynamic_spectrum` reports (and Eq. 28 written out), after a MAT round trip too; bad records and times refused |
| `FakeHardwareHost.m`, `FakeHostParameter.m` | not tests: a `stimgen.HardwareHost` with no hardware behind it, exposing the six buffer/trigger parameters a Run resolves as handles that count their writes |
| `DMRPaperTest.m` | what Escabí & Schreiner (2002) state about the stimulus, at the paper's parameters: Ω and Fm flat over their ranges (and not flat with `ErfScaling = "AsPrinted"`), the long-term correlation of Eq. 9 with its first zeros at 1.43 ms and 1/8 octave, ripple noise sharing it before and after compression with variances M²/8 and M²/12, overall level = per-carrier level + 10·log10(230), the 7350 / 14,700 upsampling factors at 44.1 kHz; and that `documentation/tools/dmr_paper_figures.m` runs. Prints `DMRPAPER` lines |
| `RecentPathsTest.m` | `stimgen.util.recent_paths`: add promotes without duplicates (case-insensitive), nine kept, remove, and the Recent submenu it builds |
| `LoggingTest.m` | `vprintf` through a `stimgen.FcnLogSink`: raw messages, the red flag, literal text, the sink's gate, uninstalling |
| `TooltipCatalogTest.m` | every `propMeta` entry has a tooltip, including the rows each `Background` type brings; every literal key passed to `stimgen.util.tooltip` resolves in `tooltips.json` |
| `BackgroundTest.m` | the ongoing background and the stimuli embedded in it: a stimulus with none is unchanged and an older struct loads as none; the noise loop's length, level (a `Noise`'s rms at that `SoundLevel`), band, seam and seed, with the global stream untouched; a tone background's amplitude is the table's voltage; `Key` equal exactly when the background is shared; an unused background setting is not a variant axis; `embedded_signal` is the tiled background plus the stimulus; the AM, gap and FM operators against their closed forms and FM refusing noise; a modulation's carrier-referenced level and `expected_offset_db`; the panel rows per background type; a `copy()` at another rate; `CapturedSignal` carrying no background |
| `LevelConventionTest.m` | a LUT voltage is a sine's peak: every rms-normalized stimulus carries a tone's rms at the same `SoundLevel` (flat table, offline), `filter_level_reference` agrees with `apply_calibration`, and on the simulated rig a Tone, an rms- and a peak-referenced `SoundFile` of the same sine and a narrow noise band all measure at their requested level the way SpotCheck measures |
| `NoiseBandTest.m` | `Noise`'s band-pass is -6 dB at each cutoff and `StopbandAttenuation` down beyond the transition, the generated spectrum is band-limited, the record does not fade in, an explicit `FilterOrder` keeps the old Hamming design, bad bands are refused |
| `GuiSmokeTest.m` | builds StimPlayer and CalibrationGui offline and drives what needs no audio device, hardware or modal dialog: every stimulus class in a bank, selection, stepping, duplicate, combination viewer, inspector, exports, bank save/load, Fs change; an offline dry run whose presentation log carries a generation record per trial, is saved and read back, and reproduces a presented segment from the file alone; a hardware Run on `FakeHardwareHost` (buffers loaded, slots triggered, hardware released) whose log is written automatically; the parameter panel rebuilt with the right rows as the Background dropdown is changed; every View item, the summary and the three settings windows on a calibration with every table; and on a live simulated rig the Measure Background, Measure Conduction Delay, Calibrate/Test Tones and Calibrate/Test Clicks buttons, each parameter window answered from a timer; the Filter Shaper opened from the calibration window's Tools menu, each target shape drawn, and a measurement and a short fit run. Logs and returns where no uifigure can be made |
| `CalibrationEngineTest.m` | `calibrate_reference` recovering the simulated 50 mV/Pa microphone, its refusal with no calibrator, `.esgc` save/load; `MicSensitivityKnown`/`known_mic_sensitivity` before and after the reference step and across save/load; tone tables recording `normative_db` and lookups scaling from it rather than the live `NormativeValue`; `restore` stamping unversioned tables; a duplicated sweep frequency being dropped and logged; the background and conduction-delay report text |
| `VersionInfoTest.m` | `stimgen.util.version_info` over fake `.git` layouts built by `GitFixture` (clone, loose and packed refs, detached HEAD, submodule gitlink, linked worktree with `commondir`, stamp file, none, stamp mismatch); `new_uuid`, `file_checksum` (SHA-256 of "abc"), `atomic_write` |
| `ShapedFilterTest.m`, `ShapedFilterRig.m` | `TargetShape` (corner at -3 dB, slope, floor, struct round trip); `Engine.fit_shaped_filter` on the simulated rig: low-pass, high-pass and band-pass fits converge and improve on the bare speaker; a rig whose response tilts after the first measurement needs several feedback iterations, each better than the last, to converge; the iteration callback is handed the speaker, then each filter as designed (taps, gain asked for, limit, gain realized) and as measured, and the record keeps every iteration; measure-only stores nothing; the equalizer and tables are untouched; nothing above the drive limit is played (`ShapedFilterRig` counts plays and their peak); `MaxBoostDb` and the no-boost band hold and are reported; the level limit and clipping abort and store nothing; cancel is atomic; `finish_early` ends a fit after the current measurement and keeps its best iteration (nothing when no filter was measured yet), and a stale request does not end the next fit; bad requests refused; `.esgc` round trip and `apply_shaped_filter`; `FilterShaper` headless, with a host `RunGuard`, and offline |
| `EsgcSchemaTest.m` | literal v1/v2/v3 structs load as before with the schema 4 fields at defaults (v1 stale-scale warning kept); current-version (5) round trip incl. `StimCalibration` proxies, `reset_calibration`, `MicSensitivitySource`; a newer version loads with a warning; `badVersion`; `describe_device` |
| `CalibrationBatchTest.m` | three locations in one batch with independent states; stable `LocationId` (edit, reload, adopt, geometry refusal, revise); each file loads alone and locations differ; recalibration never overwrites (`fileExists`); import of a bare `.esgc`; equipment records change no number and `engineSettings` mirrors the file |
| `CalibrationManifestTest.m` | `Batch.load` equals what was written; arrays and nulls in the JSON; equipment round trip and de-duplication; no subject/animal key; failed write (`FaultyFileOps`) leaves manifest and object unchanged; stale temp ignored, orphan listed; missing file, changed file, truncated manifest with recovery, unknown major, stale revision conflict; validation |
| `CalibrationStateTest.m` | every method from every state against `Batch.allowed_transitions`; only Verified is selectable (and while another location is InProgress); reasons required; verifying supersedes the older Verified record; sidecar evidence |
| `CompatibilityTest.m` | `check_compatibility` kinds with expected/actual, matching target gives nothing, sample-rate wording, bare import, unrecorded fields, output attenuation off by default; `select` returns warnings with the calibration; `TargetHardware` |
| `CalibrationSessionTest.m` | headless session on the simulated rig: complete, abandon, `Finished`, `wait`, incomplete equipment refused or marked not available, `CarryMicSensitivity`, repeat keeps the earlier file, no GUI |
| `IdentityRigAdapter.m`, `FaultyFileOps.m`, `GitFixture.m`, `CalibrationTestSupport.m`, `SequentialIds.m`, `FakeClock.m` | not tests: the simulated rig with a device identity, a failing atomic-write injection, fake `.git` layouts, shared setup, deterministic IDs and clock |
| `StreamingOutputTest.m`, `MinimalStreamingOutput.m` | `stimgen.stream.StreamingOutput` (the write-ahead output seam) through `stimgen.stream.SimulatedOutput`: write and consume round trip, ring wrap, refusing to overwrite unplayed samples, the played count (ramps in, silence and gate-closed time out, surviving `arm`), the closing ramp and instant open, the underrun latch with no stale replay, both watchdogs, `stop` never throwing (also after a disconnect), the real-time mode on an injected clock; and the abstract class's defaults |
| `StreamGeneratorTest.m` | `open_block_generator` and `stimgen.stream.ToneGenerator`: which classes stream and which raise, the options and open errors, tone blocks equal to one long block and to a one-shot `Tone`, onset and planned-end ramps landing on the planned sample across segments, headroom refusal and clipped-sample counting and clamping, the plan and record, and `stimgen.stream.regenerate` across a pause |
| `StreamNoiseTest.m` | `stimgen.stream.NoiseGenerator`: blocks equal to `fftfilt` of the concatenated white input, no periodicity at block lags, seam and windowed-rms statistics, Gaussianity, `sigma_y` against Parseval, stream rms against the gain, the anchored level equal to one-shot `Noise`, the integrated level equal on a flat table and differing on a tilted one by the predicted amount, the RNG contract (seed, block length, segments, global stream untouched), regeneration, bounded state |
| `StreamEngineTest.m`, `RecordingStreamingOutput.m`, `ManualClock.m` | `stimgen.stream.StreamEngine` on `SimulatedOutput`, driven by `tick()` and `advance_samples` with no real time: completion on the played count (tone and noise, with and without pauses), pause at mid-block, block edge, ring wrap, inside the onset ramp and right after a resume with the count frozen and the segment table checked, level and spectrum equal after a resume, the stop paths closing the gate with `RampOff`, `emergency_stop` calling `output.stop()` first (also when the output throws and when called twice), a short stall causing no underrun and a long one one `Gap` and a new ramped segment, `MaxUnderruns`, disconnect and no-progress faults with the last confirmed count, both watchdogs, one status and one heartbeat per tick, bounded write-ahead and a partial `write`, `regenerate(record, ...)` equal to the delivered samples (the gate ramp from the record applied), bounded engine state and capped record rows, the events, and the timer wiring (not its timing). `RecordingStreamingOutput` logs call order and injects throws; `ManualClock` is an injectable clock |
| `PatchTest.m` | `stimgen.Patch` where it meets code shared with every stimulus: `StimType.list` reaching a class folder and skipping a `Hidden` class, constructor defaults and a caller's values (graph parameters included) winning over them, the `Background*` properties surviving graph edits and a struct round trip, every preset restored from its struct, an independent `copy()`, every component kind carrying catalog tooltips and rendering, node sections placed between Waveform and Level, and the level convention (a tone's rms at the same `SoundLevel` for each `LevelReference`; `Filtered` refused without an equalizer) |
| `ContinuousTest.m` | the continuous stimuli and `stimgen.AM` without an audio device: listing, constructor defaults (48 kHz, 1 s, no gate, no background) and a caller's values winning; the tone block snapped to whole cycles and seamless, `OnsetPhase` in degrees; the noise block exactly band-limited, rms 1, reproducible from a `RandomStream` with the global stream untouched; band errors; a tone's rms at the same `SoundLevel`; the equalizer folded into the noise spectrum and refused at another rate; the envelope source built at the carrier's rate and a bad name refused; settings through a struct round trip; a `copy()` with its own modulator and no stream; the panel rows and button contract; refusal as a block generator; `Stream` refusing a missing or non-finite carrier before any device is opened; the AM envelope, and `AMnoise` built on it with no `EnvelopeOnly`. Nothing calls `start()` |

Test data is generated into temporary folders and deleted afterwards. A
fixture that has to live in the repository goes under `tests/`, where
`.gitignore` does not exclude `.wav` and `.flac` files.
