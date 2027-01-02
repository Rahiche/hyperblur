# Level Lab 120 · iPad experiments

[Interactive timeline](Motion.html) · [Slow motion](Replay.mp4) · [Four-response study](Research/Study.html) · [Metal source](Source/App/Blur.metal)

**On the connected 12.9-inch M1 iPad Pro the one-frame test averaged 61.35 fps at 12 bits and 118.17 fps at 13 bits across eight comparable runs. The first four runs averaged 61.03 and 119.87 respectively.** Use Level Lab 120 in landscape. Dismiss the results card with Done, press Play and switch between 12-bit and 13-bit. Move the focus with a finger. Tap **Run A/B** to measure a fresh matched sequence. Use **1-frame replay** to see both sides at one eighth speed. The original iPhone and iPad clips remain in the app. To return to this test from another grid, choose **iPad stress** from the grid menu.

## How to interpret this

| Queue and experiment | 12-bit, 7 fields | 13-bit, 6 fields | Intervals above 10.42 ms, 12 / 13 |
|---|---:|---:|---:|
| 1 frame, initial sweep | 59.97 | 119.93 | 148 / 0 |
| 1 frame, ABBA | 61.05 | 119.93 | 672 / 0 |
| 1 frame, BAAB | 62.01 | 119.85 | 657 / 1 |
| 1 frame, initial install BAAB | 59.87 | 119.81 | 458 / 1 |
| 3 frames, ABBA control | 119.93 | 119.93 | 0 / 0 |

The new build repeats the original setting at [59.95 versus 119.85 fps](Pad/retest/summary.csv) in a separate ABBA follow-up. The four original one-frame runs above form the early pool. The eight-run figure includes all four follow-ups below.

The selected setting is a 1040 × 585 FP32 grid, 1920 × 1080 BGRA8 output and 2732 × 1536 drawable. Both modes animate identical photographs and a moving focus band at the same speed. Only one version renders at a time. Both request 120 Hz. The same queue applies to both. **Tap 3 frames** to see how buffering changes the outcome. This comparison was selected by a search. The viewer includes every setting tried. These observations describe the connected iPad on iPadOS 17.5.1 and have no implied duration or device guarantee.

In **1 frame** mode, each display callback tries to acquire one available slot without blocking. If the previous command has not signaled completion, this opportunity passes without encoding. On the next callback the renderer takes the newest animation time. This makes the cost of going over budget abrupt. It keeps older work from filling the GPU queue, at the cost of possible skipped updates. It does not measure touch-to-photon latency. No FPS cap, artificial sleep or version-specific delay was added. In the early pool, the 12-bit configuration missed 2,037 opportunities this way and the 13-bit one missed two. Both showed every submitted frame in the early comparison. There were 1,935 long display intervals out of 2,105 vs 2 out of 4,141. Median GPU command durations were 8.21 and 6.81 ms. The apparent near-doubling of displayed rate comes from the deadline and queue policy. The faster GPU work alone does not explain that ratio.

With **3 frames** allowed, the same grid gave a median 7.61 vs 6.81 ms on the GPU, with both at 119.93 fps. Median time from entering the draw callback to display was about 23.90 vs 16.05 ms in that run. The system can change scheduling, power states and clock rates. Queue depth affects throughput and can affect GPU time. No energy claim follows.

## Timing, validation and reproduction

Metal [presentedTime](https://developer.apple.com/documentation/metal/mtldrawable/presentedtime) values give actual displayed spacing. The pooled rate divides the number of positive within-block intervals by their total duration. Intervals crossing a warm-up or switch are excluded. GPU time is the elapsed time of a completed full-frame Metal command, including preview draw. CPU submission and completion notification also consume part of the budget. Long gaps mean more than 1.25 nominal refresh periods. The display link can vary its cadence. The replay uses the first 2.5 seconds per mode of pairA, re-rendered by that iPad after timing. Its short-clip rates differ from the pooled rates. Movie generation checks the recorded pose order and timestamps and replays them at 60 fps slowed 8×. There was no screen recording during measurement. The output timing grid represents approximately 2.08 ms on the original clock.

The first trial used the original app. gap2 and gap3 used Archive/probe, gap4 used Archive/probe2, and gap5 and pairA, B and C used Archive/hud. The two-drawable test and the one-frame [Metal display link](https://developer.apple.com/documentation/quartzcore/cametaldisplaylink/preferredframelatency) test are separate experiments. The local build here retains one- and three-command operation, plus the original clips. The HUD now refreshes two UIKit labels directly, avoiding layout of the entire SwiftUI hierarchy four times per second. That change substantially reduced hitches in the one-frame experiment. The runs occurred sequentially and did not isolate every system effect.

Open Source/LevelLab.xcodeproj in Xcode. Choose **Level Lab 120 iOS**, your development team, a unique bundle ID if needed and a physical ProMotion device. Use Release without debugging, validation or recording. Xcode 16.4 was used here. The device must be paired and unlocked. The foreground app suspends idle sleep and leaves system security settings untouched. Return to the Home Screen to allow normal auto-lock. The signed development build has a finite lifetime.

For command-line capture install that build and export DEVICE as the identifier from xcrun devicectl list devices. Update the bundle ID in tether.sh if needed. Choose fresh run names. Wait for the result before each fetch. The tethered A/B defaults to four 4 s blocks with 1.05 s warm-up each. The research app has a separate bundle and helper under Live.

```sh
PACE_POLICY=latest PACE_SECONDS=6 PACE_CLIP=1 ./tether.sh launch newA 1040
./tether.sh fetch newA
PACE_POLICY=latest PACE_SECONDS=6 PACE_REVERSE=1 ./tether.sh launch newB 1040
./tether.sh fetch newB
PACE_POLICY=standard PACE_SECONDS=6 ./tether.sh launch control 1040
./tether.sh fetch control
python3 -B report.py
python3 -B movie.py Pad/pairA Replay.mp4
python3 -B tools/test_viewer.py
```

The report uses the saved runs named in ipad.json. Analysis needs Python 3. The video script also uses Pillow, ffmpeg, ffprobe and system Menlo and Arial fonts. The optional browser test needs Playwright with Chrome. Copy Replay.mp4 into the demo’s Documents folder as StressReplay.mp4 and relaunch to enable the replay button in a fresh install.

```sh
xcrun devicectl device copy to --device "$DEVICE" --domain-type appDataContainer --domain-identifier org.hyperblur.LevelPace --source Replay.mp4 --destination Documents/StressReplay.mp4
```

## Next performance test

[Four responses](Research/Study.html) studies a different decoder with its own proof and benchmark controls. Launch **Level Probe** on the iPad to compare six and four stored fields with the same horizontal tap sharing. The project is under Live/Source. The shader and timings for these experiments are separate from Level Lab 120. The benchmark runner under Research/Source uses the Level Probe bundle ID. Install the live project last to return to interactive use.


## Repeating the test with an optimized baseline

Open the grid menu and choose **Share horizontal reads**. Set **1080p output → 1152 × 648** and **1 frame**. This keeps the same image data, vertical computation and decoder. Every horizontal input tap is reused across all levels. Select **iPad stress** to reset both resolution and filter strategy. These follow-ups are included in the timeline separately. The menu option applies equally to 12-bit and 13-bit.

| Setting | 12-bit fps | 13-bit fps | Long intervals, 12 / 13 |
|---|---:|---:|---:|
| Original grid 1040, shared reads | 119.83 | 119.43 | 1 / 5 |
| 1152 shared, ABBA | 84.43 | 119.83 | 339 / 1 |
| 1152 shared, BAAB | 59.92 | 119.63 | 566 / 3 |
| 1152 shared, ABBA with 3 slots | 119.93 | 119.93 | 0 / 0 |

At 1040, either optimized version nearly fills the display. We picked 1152 from the seven-width sweep, then repeated it with five seconds of measurement per block and 1.05 seconds of warm-up. The original cliff moved to a larger grid. The change in the 12-bit result between runs is large and reproducible throughput cannot be inferred from one pass. A setting that performs well on this iPad may not transfer. For scripts set PACE_SHARED=1. The initial installation is preserved under Archive/installed/App. The final default remains 1040 with separate reads for the recorded experiment.

## Level Probe on the iPad

Open **Level Probe** in landscape. Its default compares 6 fields with 4 at 1360 × 765 on a 1080p output, with 3 frames in flight. Tap the grid menu and choose **4K demo · 1040 px · Fast**. Use **Field storage** to change all field and scratch textures together. FP32 and centered FP16 use explicit bilinear interpolation. Fast uses centered FP16 and a hardware sampler. All three retain FP32 arithmetic in the channel accumulators. The screen shows a rescaled preview of a 4K output texture. The rendering pipeline uses animated photographs. This is not a 4K display or a 4K video decoder benchmark. The speed of hardware sampling does not carry the mathematical guarantee.

[Run records](Live/Pad) · [Four versus six slow motion](Live/Four.mp4) · [Live project](Live/Source/LevelLab.xcodeproj). The earlier 1360 tests used Archive/probeFields. Run Live/tether.sh with PACE_WIDTH=3840, PACE_POLICY=standard and PACE_STORAGE=FP32, FP16 or Fast. For the in-app replay, place Live/Four.mp4 at Documents/StressReplay.mp4 in the **org.hyperblur.FourProbe** container, distinct from the first app.

**For the larger buffered 4K comparison**, select **4K demo**, then **4K output → 1360 × 765**, leaving **3 frames** active. [Play the buffered replay](Live/Buffered.mp4) or use the [results and full traces](Research/Study.html). The working grid and render target are independent. The demo pans and crossfades two 1376 × 768 assets. The preview on the iPad is 2732 × 1536. The Fast sampler is a separate practical experiment.

To regenerate the second app’s two videos, change into Live and run the following.

```sh
python3 -B movie.py Pad/bankC Four.mp4
python3 -B movie.py Pad/bigClip Buffered.mp4
```

[Proof](Research/Proof.md) · [Finite-precision storage](Research/Storage.md) · [Reproduction steps](Research/Methods.md). From this directory use python3 -B rootverify.py to recalculate the displayed rates from every recorded block and check the embedded table, raw command counts and frame comparisons.

## Complete follow-up

Each row uses 1040 × 585 with one slot and the original horizontal reads. At the start of the first late BAAB run the 13-bit path dropped to 93.70 fps for one measured block and ended with 119.93. Its initial 131 busy callbacks are part of the rates here. Changing clocks, charging limits, prior work and display scheduling are possible factors. The logs do not establish a cause. We selected the two additional repetitions after that dip. The iPad ran for one session under changing conditions.

| Session | 12-bit fps | 13-bit fps | Long gaps, 12 / 13 |
|---|---:|---:|---:|
| [1 frame · final build](Pad/retest/perBlock.csv) | 59.95 | 119.85 | 682 / 1 |
| [1 frame · late dip](Pad/handoff/perBlock.csv) | 59.97 | 106.82 | 574 / 123 |
| [1 frame · repeat BAAB](Pad/lateReverse/perBlock.csv) | 63.74 | 119.83 | 533 / 1 |
| [1 frame · repeat ABBA](Pad/lateForward/perBlock.csv) | 63.18 | 119.93 | 542 / 0 |
| Late pool | 61.62 | 116.76 | 2331 / 125 |
| All eight | 61.35 | 118.17 | 4266 / 127 |

The full pool contains 4684 and 9038 intervals. Its median full-frame GPU times are 8.22 and 6.82 ms. The 95th percentile display gaps are 20.85 and 8.34 ms. The 13-bit setting had 127 long intervals, so this is a near-ceiling demonstration with occasional dips. [Detailed pooled counts](Pad/repeats.csv).
