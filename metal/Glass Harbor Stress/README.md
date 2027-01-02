# Glass Harbor Stress

[Interactive display timings](../HyperBlur%20Findings/Display.html) · [iPhone 16 Pro sweep](Measurements/iphone-sweep-summary.csv) · [Single blur timings](../HyperBlur%20Findings/Single%20blur/README.md)

**iPhone 16 Pro, two physical runs.** At 20 simultaneous 1080p strengths, HyperBlur delivered **119.98 fps** and Apple MPS delivered **100.88 fps**. At 16 both reached 119.98. These are short, deliberately heavy tests. [See the mobile data below](#physical-iphone-16-pro-ios-183).

## Apple M3, macOS 26.3, Xcode 16.4 Release, 60 Hz display

Across all five runs that included 52 focus levels, HyperBlur averaged 59.83 fps versus 51.49 for MPS. The table below shows the original two confirmation runs. Both filters use the same animated 1920×1080 source, 24 interactive bubbles and clamped BGRA8 output for every strength. The default macOS window rendered to a 1920×1033 drawable. These FPS figures come directly from Metal presentation timestamps.

| Levels | Method | Run A FPS | Run B FPS | Pooled FPS | Missed slots | Frame GPU p50 ms | p95 ms | Max ms |
|---:|:---|---:|---:|---:|---:|---:|---:|---:|
| 52 | HyperBlur | 60.00 | 60.00 | 60.00 | 0 | 15.524 | 16.384 | 19.737 |
| 52 | MPS | 52.37 | 53.62 | 53.00 | 70 | 26.273 | 31.680 | 34.561 |
| 54 | HyperBlur | 60.00 | 60.00 | 60.00 | 0 | 15.943 | 16.906 | 23.259 |
| 54 | MPS | 51.95 | 51.95 | 51.95 | 80 | 26.176 | 32.762 | 34.425 |
| 56 | HyperBlur | 60.00 | 59.80 | 59.90 | 1 | 16.243 | 16.734 | 17.393 |
| 56 | MPS | 49.93 | 50.10 | 50.02 | 99 | 27.600 | 33.161 | 38.706 |

The table combines two confirmation tests in opposite load orders, 52→54→56 and 56→54→52. Each filter ran four timed blocks per load totaling ten seconds, with 0.75 s of warmup before each 2.5 s block. The [pooled data](Measurements/Pooled.csv) and [individual phase summaries](Measurements/finalA-summary.csv) include every tested level. Review [run B](Measurements/finalB-summary.csv) for the reverse order. All submitted frame measurements are also in the same folder.

**How we selected the loads.** The exploratory sweep suggested 40–44 levels, but both filters reached approximately 60 FPS in longer repeats at 42 and 44. The extended sweep found separation between 48 and 56, then both missed slots at 60. We chose 52, 54 and 56 for the two final runs and set the Mac default to 54 before running them. The supporting CSVs include the short smoke test, original sweep, longer first confirmation and extended sweep. Two screenshots were taken during the exploratory sweep. No screenshots or recording were taken in the final two trials. A different device or clock state may shift this range.

### Later repeat on this same Mac

The threshold varies with current system conditions. In two manual 54-level runs during desktop inspection, HyperBlur / MPS showed 45.5 / 38.6 and 45.4 / 36.9 fps. These are observed HUD readings only. A [later automated replay](Measurements/recheck-summary.csv) of the delivered app, without taking screenshots, produced 55.27 / 45.68 fps at 54 (47 / 142 missed slots). At **46** both orders gave **60.00 / 52.30 fps** (0 / 38 pooled missed slots). With 36, both delivered 60. Use the level controls to find the relevant load on your own system. The default does not guarantee a specific rate. We did not instrument GPU frequency or energy use.

The revised HUD build also ran the [46, 54, 52 sequence](Measurements/delivered-summary.csv). At 52, HyperBlur delivered 60.00 versus 49.93 fps. We selected 52 as the startup setting because it had been steadier than 54. The [fresh launch of that default](Measurements/default-summary.csv) produced 59.40 versus 50.07 fps. Pooling [all five recorded runs containing 52 levels](Measurements/EveryMacRun.csv), including the exploratory sweep and that final check, gives **59.83 / 51.49 fps** and a shortfall of **4 / 203** target intervals. This is about 24 seconds of measurement per implementation in ten separate blocks. It is not a sustained thermal run.

The [edge check](../HyperBlur%20Findings/Edges/README.md) covers the main 52/54/56-level loads on this M3. The [interactive timing report](../HyperBlur%20Findings/Display.html) includes the reverse sweep, two selected confirmations and the later run.

## Try it

Open **Glass Harbor Stress.app**. The top left switches between HyperBlur and Apple MPS. Tap the **focus levels ↻** label to jump between presets and use **−** or **+** for single steps. Start at 52 on an M3 or 20 on the iPhone 16 Pro. When both drop frames, decrease the level count. When both reach the target, raise it. Add a drop by clicking on empty glass or drag a bubble. Select **Run A/B** to reset to 24 drops and measure both methods twice, in opposite orders. Each of four phases warms up for 0.65 s and samples for 3 s. The result compares the complete sampled periods. Live values show up to the last two seconds since a reset.

- **Displayed FPS** uses Metal presentation timestamps. It counts consecutive intervals divided by their combined duration, skipping blank or zero timestamps and excluding gaps across phase boundaries.
- **Shortfall** estimates missing intervals relative to the target. For each block, multiply elapsed presentation time by target Hz, round once and subtract the observed interval count, with a minimum of zero. On ProMotion a 12.5 ms interval occupies 1.5 target periods at 120 Hz. Rounding every gap individually would overcount. The CSV column is called `missed`. This is a rate deficit, not a count of GPU failures. A submitted frame can be shown late and still count as displayed. The CSV summary reports unshown submissions separately.
- **GPU frame P50, P95 and peak** are elapsed milliseconds between `gpuStartTime` and `gpuEndTime` on the completed command buffer. That includes the moving scene, all blurs, glass and overlay composite. It excludes CPU encoding, app startup and the subsequent display wait. Up to three frames can be in flight. GPU intervals can overlap or include scheduling delays. Do not invert these times to infer FPS or interpret them as a single blur's cost.
- **Target** is the lesser of the screen maximum and 120 Hz. An adaptive screen, thermal state and other work can change delivery. The Mac used for this report has a 60 Hz screen.

## Physical iPhone 16 Pro, iOS 18.3

**The 120 fps advantage repeated.** A second physical-device Test Lab execution tested the 20-level load at both the beginning and the end, with the starting method reversed. There were 0.75 s of warmup and 3 s of measurement per block. At 20 levels HyperBlur delivered 119.98 versus 100.44 fps for MPS in the [confirmation alone](Measurements/iphone-confirm-summary.csv). All 5,468 measurements in this execution had both timestamps. We do not assume the two jobs used the same individual handset.

### Combined result for the repeated loads

| Levels | HyperBlur / MPS fps | Estimated shortfall | Median GPU ms | p95 GPU ms | Max GPU ms |
|---:|---:|---:|---:|---:|---:|
| 16 | 119.98 / 119.98 | 0 / 0 | 6.553 / 7.760 | 7.887 / 8.242 | 8.315 / 9.460 |
| 18 | 119.98 / 111.93 | 0 / 79 | 7.083 / 11.094 | 7.406 / 13.142 | 8.347 / 14.440 |
| 20 | 119.98 / 100.88 | 0 / 300 | 7.752 / 12.025 | 8.171 / 14.985 | 12.501 / 17.155 |

At 20 levels, each method has six measured blocks totaling about 15.8 s across the two jobs. All six HyperBlur blocks delivered 119.98 fps. MPS ranged from 96.86 to 103.07. The shortfall sums the estimated number of target intervals missing in each block. A shortfall of 300 means the app delivered fewer frames than a 120 Hz target would allow. It does not mean the OS discarded 300 submitted drawables. The [combined table](Measurements/iPhonePooled.csv) is reproducible with `python3 pooled.py Measurements/iphone-sweep.csv Measurements/iphone-confirm.csv`. [Raw confirmation](Measurements/iphone-confirm.csv) · [Raw sweep](Measurements/iphone-sweep.csv)

### Initial load sweep

The [full sweep](Measurements/iphone-sweep.csv) recorded 8,399 submitted frames across ten loads and 40 blocks. Every row has a unique positive presentation time within its block and a completed GPU timestamp. The original sharp scene and each blur are 1920×1080 BGRA8. The landscape drawable was 1355×762, presented with a 120 Hz target. The filtered layers are real full-size textures. These are measured presentation rates, not reciprocal GPU timings.

| Levels | HyperBlur / MPS fps | Shortfall from target | Median GPU ms | p95 GPU ms | Max GPU ms |
|---:|---:|---:|---:|---:|---:|
| 5, 8, 10, 12 and 14 | 119.98 / 119.98 each | 0 / 0 each | See CSV | See CSV | See CSV |
| 16 | 119.98 / 119.98 | 0 / 0 | 6.454 / 7.645 | 6.793 / 7.938 | 7.234 / 8.732 |
| 18 | 119.98 / 112.97 | 0 / 27 | 7.135 / 11.049 | 7.329 / 13.070 | 7.670 / 13.758 |
| 20 | 119.98 / 102.27 | 0 / 67 | 7.618 / 11.683 | 7.952 / 14.612 | 8.234 / 15.142 |
| 22 | 105.41 / 72.01 | 55 / 183 | 8.835 / 17.986 | 18.108 / 30.600 | 19.540 / 32.034 |
| 24 | 84.05 / 53.35 | 136 / 251 | 18.399 / 30.626 | 20.678 / 32.892 | 22.090 / 33.674 |

Each pair lists HyperBlur first. The selected 20-level block order was MPS, HyperBlur, HyperBlur, MPS. The observed FPS in that order were 103.07, 119.98, 119.98 and 101.48. Each block had 0.65 s of warmup and 1.9 s of measured wall time. Two 20-level blocks per method therefore cover about 3.8 s, far short of a sustained thermal test. The 22-level case varied substantially between repeats. This sweep increased the load over time. The result supports a comparison within a load, and the device state can change as the test proceeds.

The first mobile attempt reached its cloud timeout before completing the schedule. It supplied no rows. The next attempt used a longer timeout. The sweep’s summary has been recomputed from the raw presentation timestamps with the adaptive-refresh correction above. This leaves both FPS and GPU measurements unchanged.

## Workload

One Metal queue submits one command buffer per frame. A 2× Light Run scene is freshly rendered at 1920×1080. Each focus level independently blurs that sharp BGRA8 source into a different 1920×1080 slice of a private texture array. Levels span 16 through 80 source pixels evenly, with one level using 32. The only processing change is the filter. MPS uses `MPSImageGaussianBlur` with clamped edges. HyperBlur uses a reusable plan with the same nominal strength and clamped edges. It approximates a wide blur and need not give identical pixels. The same fragment pass interpolates neighboring slices in horizontal depth for the glow and refracted glass. Every slice contributes. The HUD runs on a separate CPU drawing queue and refreshes about five times a second.

The 24-drop path and animation run from the same clock origin each phase. Different delivered rates give different time samples. Extra focus levels increase load while refining a continuous depth gradient. This is deliberately a stress test. Most interfaces could use far fewer levels or render that effect differently. The ordinary one-blur path can already reach the screen ceiling with either implementation. A 54-level BGRA8 array alone uses about 427 MiB before scratch and alignment. Measurements apply to the tested device and load.

## Reproduce on a Mac

Keep the app visible. Leave the default window size and avoid other GPU-heavy activity. Run from the folder containing this file with Python 3 and the Apple silicon app.

```sh
./repeat.sh pilot
./repeat.sh confirm
```

Each invocation creates a fresh directory in `Measurements`. An independent run can use the executable directly.

```sh
out="$(mktemp -d)"
GLASS_FRAMES="$out/frames.csv" STRESS_LEVELS=40,44 STRESS_SECONDS=3 STRESS_WARMUP=1 \
  "Glass Harbor Stress.app/Contents/MacOS/Glass Harbor"
python3 summarize.py "$out/frames.csv"
```

Every automatic run starts with 3 s of lead-in. Each listed load tests HyperBlur, MPS, MPS, HyperBlur or the reverse, alternating the starting filter between loads. A half-second drain allows the final callbacks to finish before CSV export and exit. The summary pools only within-phase intervals and interpolates percentiles. `animation_clock_s` is the requested display-link timestamp. The timed animation uses elapsed wall time since the phase's sampling window began. `presented_s` comes from the drawable's actual presentation, on the same monotonic timebase.

## Build

Open `Source/Examples/Glass/GlassHarbor.xcodeproj` in Xcode. The shared **Glass Harbor** and **Glass Harbor iOS** schemes use the neighboring local Swift package. Use Release on physical hardware with a Metal GPU supporting Apple family 4 or later. Configure signing in Xcode for a personal iOS device. The simulator has no trustworthy display or GPU timing. The optional Game Loop build uses the `HARBOR_GAME_LOOP` and `HARBOR_REFRESH_PROBE` compile conditions and the URL defaults in `Measurements/GameLoop.plist` as the Info.plist file. It tests 20, 18, 16 and 20 levels with a 0.75 s warmup and 3 s measured per phase and exports `GameLoopResults/frames.csv`. Allow at least 180 seconds for the cloud runner including setup. Normal iOS builds start at 20 levels on newer ProMotion devices supporting Apple GPU family 9, otherwise 7. A 20-level stack uses about 158 MiB before scratch and alignment. No signing profile or credential is bundled.

The [headless study](Headless/README.md) uses independent time-offset scene layers. Its GPU figures answer a different question and do not feed these FPS measurements.

### Reproducibility notes

The two main Mac runs preceded a minor HUD update with tap-to-cycle presets and the new shortfall computation. The two reporting methods agree on every original Mac sample group. The Metal rendering and blur code are unchanged. The same app now also offers a wider iOS adjustment range. From a fresh copy of `Source`, apply `Measurements/Stress.patch` with git apply to reproduce the previous Mac source or `Measurements/StressPhoneB.patch` to reproduce the iPhone sweep schedule. Use the path to the patch outside your source copy. Use Measurements/StressPhoneC.patch to restore the preceding Mac startup preset used for the delivered.csv run. It has no effect on the iOS build. The earliest Mac pilot differences are recorded separately in `Measurements/pilot-source.patch`. The [edge study](../HyperBlur%20Findings/Edges/README.md) was run on an M3. The phone tests use the same nominal strengths but have no separate device-specific edge calibration.
