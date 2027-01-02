# Level Lab 120

[Watch the iPhone run](Motion.html) · [Watch the iPad run](iPad.html) · [Open the Xcode project](Source/LevelLab.xcodeproj)

**With the same moving scene at 1920 × 1080, six stored levels at 13-bit interpolation held the ProMotion ceiling at settings where seven levels at 12 bits missed it.** Each side ran alone on the device. Both used FP32 textures. The work saved comes from skipping a whole blur level. The extra interpolation bit enables that choice for this filter family and accuracy criterion.

| Device and blur grid | Mode | Displayed fps | Gaps over 10.42 ms | 95th percentile spacing | Median GPU time | GPU p95 | Stored levels |
|---|---|---:|---:|---:|---:|---:|---:|
| iPhone 16 Pro · 992 × 558 | 12-bit | 114.09 | 404 / 3,914 | 12.50 ms | 10.98 ms | 14.72 ms | 61.03 MiB |
| Same | 13-bit | 119.98 | 0 / 4,110 | 8.33 ms | 7.60 ms | 7.96 ms | 52.31 MiB |
| iPad Pro M1 12.9″ · 1120 × 630 | 12-bit | 113.01 | 209 / 3,413 | 16.67 ms | 11.60 ms | 14.36 ms | 76.56 MiB |
| Same | 13-bit | 119.93 | 0 / 3,620 | 8.34 ms | 7.67 ms | 9.32 ms | 65.63 MiB |

The GPU columns measure elapsed time for the full Metal command buffer, including source animation, blur, composite and preview draw. These times can overlap across frames. They include any GPU scheduling stalls within the interval and do not measure pure shader duration. The respective median reductions were 30.8% and 33.9%. The stored array alone saved 8.72 MiB and 10.94 MiB. The equally sized horizontal-pass array also lost one slice. Neither number measures total app memory. No energy or battery-life estimate follows from these timings.

### What to look for

On the iPad, tap **Done** if the results card is visible, then **Play**. Tap **12-bit** and **13-bit** as the signs pan across the street. At the measured iPad setting roughly one in sixteen 12-bit intervals lasted two display periods. This can look like an occasional hitch. Tap **iPad replay** or **iPhone replay** to examine those intervals at one-eighth speed. The overlaid replay rates describe the short clips. Use **Run A/B** to measure the live device again.

The iPhone result pools **nine measured blocks per mode** over five runs, about 34.3 seconds per mode. The iPad result pools **seven blocks per mode** over four runs, about 30.2 seconds per mode. Each includes the initial 120 Hz sweep at the selected setting and every matching follow-up. The longer checks included both orders. Every 13-bit block at these settings was free of long gaps. Every 12-bit block showed some, although early portions could look just as smooth. Every submitted measured frame in these comparisons had a positive presentation timestamp. The difference was in how long frames stayed on screen.

### Limits and negative results

The grid sizes were selected by searching for the crossover on each device. The comparison within each pair is matched. The devices used different grids, so the table cannot rank device speed. These short trials show a real operating point, with no guarantee that it persists under heat, changing battery conditions, other apps or different media. Both can hold the ceiling on lighter loads. Both can miss it on heavier loads. At 4K output and 768 × 432 on iPhone, the short sweep reached 114.24 vs 119.98 fps, but two longer follow-ups reached only 103.18 vs 109.43 and 100.66 vs 107.15 fps. The iPad held the ceiling in both modes at the iPhone setting and missed it in both at 1184 × 666. The viewers include failed settings and raw timestamps.

The attached iPad initially issued only 59.97 callbacks per second, even when idle and with Low Power Mode off. A later check reached 119.93 while charging. We did not establish the cause of that change. The two initial 60 Hz sweeps are included separately in the iPad table. The same fixed threshold flags all those 16.68 ms intervals as long relative to 120 Hz. They are excluded from the ProMotion comparison. The iPad reported 5% charge while connected to power and nominal thermal state for the 120 Hz checks. No passcode, lock or accessibility settings were changed by the test software.

### Data and exact settings

* [iPhone frame statistics](Results/pooled.csv) use hd, field, flip, confirm and warmed. The most recent pair used five seconds of warm-up plus five seconds measured per block in each order. This pair alone delivered 113.68 vs 119.98 and 116.38 vs 119.98 fps.
* [iPad frame statistics](Pad/pooled.csv) use padspeed, padA, padB and padLive. The sweep covered 736, 864, 992, 1120, 800, 928, 1056 and 1184 pixels in that order. The two five-second-per-block follow-ups delivered 113.63 vs 119.93 and 111.81 vs 119.93 fps. The four-second-per-block check in the installed build reached 113.55 vs 119.93 fps.
* Archive/pad corresponds to padscan, Archive/pad4 to padfour, Archive/charging to padspeed and padA/B with the idle diagnostic off, and Source/App to padLive. The small diagnostic logs in Pad are separate from the blur tests. The first clear-only probe logged only two phases. The idle CADisplayLink probe and the independent CAMetalDisplayLink probe both confirmed the initial 60 Hz cadence.
* Every folder contains blocks.csv and frames.csv, with the per-block, summary and trace files generated by analyze.py. Device IDs in device.txt identify models. Matrix IDs in the protocol identify private Test Lab runs. No cloud access is required for the saved data.

## Try the live test

Open **Source/LevelLab.xcodeproj** in Xcode. Select **Level Lab 120 iOS** and a signing team for your physical ProMotion iPhone or iPad. Choose Release for the Run action. Run without Metal validation, a debugger or screen recording. In landscape, watch the signs and people cross the narrow focus band. Toggle **12-bit** and **13-bit** while the motion continues. Drag to change focus and angle, tap the scope to recenter or press pause to hold the scene.

Tap **Run A/B** for four matched blocks, first 12, then 13, 13 and 12. Each block gets 1.05 seconds of warm-up and four seconds of measurement. The animation clock starts at the same point each time. During ordinary play, FPS uses the most recent second of positive presentation times. The GPU number is the median duration of recent whole-frame command buffers. They describe the current device. An iPhone can reduce the refresh rate or GPU speed in different operating conditions.

The grid menu adjusts the work equally for both modes. If both reach 120, try **Heavier**. If both miss, try **Lighter**. Each step changes the grid width by 16 and the height by nine. You can also select a specific grid and 1080p or 4K output. A denser grid produces a lighter-looking blur. The algorithm comparison always uses identical grids. The source motion speed and number of visible processing stages are never adjusted independently.

**Level Lab 120.app** is the native Apple silicon Mac build. Its upper-right readout shows the local display limit. The Mac used to develop this example has a 60 Hz display, so it cannot demonstrate 120 Hz in real time. Use **iPhone replay** for the comparison. The iOS simulator lacks the drawable presentation callback and is preview-only. The included archive has a source project, without a provisioning profile for a personal iPhone.

## What each frame does

[Levels.swift](Source/App/Levels.swift) retains the 19 × 19, four-residue-class filter family of the checked interpolation model. Seven knots use the exact samples at the log7 proposals' second moments. Six use the certified 8,191-denominator knot set. The labels refer to rounding the variance interpolation weight to one of 4,096 or 8,192 values. Both use FP32 arithmetic for this blend. The benchmark's ideal arithmetic result concerns the two-code error bound on a common grid. It gives no guarantee about GPU time, frame rate or the final packed image.

[Blur.metal](Source/App/Blur.metal) animates the same two 1376 × 768 project images, writes a full BGRA8 texture, resamples the frame onto a common FP32 grid, and builds each level with horizontal and vertical passes. Every output pixel interpolates the two adjacent levels by variance. The animation crosses between the photos as the moving sharp band mixes in source detail. The compositor writes an actual 3840 × 2160 or 1920 × 1080 output texture, then scales it to a 2032 × 1143 landscape Metal drawable on these iPhones or 2732 × 1536 on the attached iPad. This is a live effects workload on animated photos, without video decoding. Both modes have the same edge rule, motion function, output size, UI and presentation policy. There is no second blur stack running in the background. There are no artificial stalls, inserted dropped frames or different FPS caps.

Both variants allocate a full grid array for the final stored levels and another of the same size for the intermediate pass. The frame log records the [Metal allocation size](https://developer.apple.com/documentation/metal/mtlresource/allocatedsize) of the stored array only. Six slices need 14.29% less storage than seven here. This does not predict the percentage change in application memory.

## Measurement protocol

The app [requests 120 Hz from ProMotion](https://developer.apple.com/documentation/quartzcore/optimizing-iphone-and-ipad-apps-to-support-promotion-displays). A display link supplies the target animation time. Up to three frames may be in flight. [Renderer.swift](Source/App/Renderer.swift) records [MTLDrawable.presentedTime](https://developer.apple.com/documentation/metal/mtldrawable/presentedtime) after presentation. FPS is the total number of positive within-block intervals divided by their total duration. Warm-up frames are excluded. Block transitions never contribute gaps. The two modes have equal measured wall time by design, so a slower mode produces fewer frames. See blocks.csv for skipped encoder opportunities and frames.csv for every measured submission.

A 120 Hz refresh interval is about 8.33 ms. The highest steady rates were about 119.98 fps on the iPhone and 119.93 fps on the iPad. A long gap is more than 10.42 ms, or 1.25 nominal periods. A 12.50 ms gap counts as long even though it is shorter than two nominal periods. ProMotion can change cadence. A longer gap does not establish that a submitted frame was discarded. An interval estimate of missing 120 Hz periods is provided separately. The GPU time is the difference of completed [gpuEndTime](https://developer.apple.com/documentation/metal/mtlcommandbuffer/gpuendtime) and [gpuStartTime](https://developer.apple.com/documentation/metal/mtlcommandbuffer/gpustarttime) in the same command buffer. It includes the preview draw. Overlapping command buffers can have durations above the presentation interval, making reciprocal GPU time an unreliable FPS estimator.

All phone trials used Firebase Test Lab's physical iPhone 16 Pro target. Each reported iPhone17,1, Apple A18 Pro GPU and iOS 18.3.2. Test Lab may assign different handsets. The observed thermal state is logged as an integer per submitted frame. Zero indicates nominal and one indicates fair. Two indicates serious. Those snapshots do not capture every source of drift. All sessions used the same compiler configuration, apart from named test switches and optional post-run export. Cloud billing totals were unavailable.

## Replay integrity

After completing each replay-enabled test, the phone wrote out the frame and callback records, released the live render targets, then rebuilt the poses for each side's selected measured block at the featured width. [Audit.swift](Source/App/Audit.swift) uses the saved animation times and the same full-resolution GPU path, with a final 960 × 540 render for each video. No encoder ran during the measurement. The two poses*.mp4 files per job are indexed frame stores. Their container rate is arbitrary. Use poses.csv to pair each stored frame with the original presentation time.

[movie.py](movie.py) checks the count, order and target and presentation timestamps against frames.csv. It aligns the first visible frame of each mode, expands the actual elapsed presentation time by eight, then samples at 60 fps without interpolating motion. This rounds the original timing to a 2.08 ms grid. The graph uses the unrounded measurements. During each interval the label shows how long that frame remains visible. The clip rates cover the shown excerpts. The summary uses the longer live measurements. Playback is a reconstruction of measured cadence using device-rendered frames. No audio is included.

## Reproduction

Keep the HTML, PNG, MP4 and data folders together. The visual reports run locally. The 60 fps movies present the measured intervals eight times slower. The first two and a half seconds of the first block per mode in the forward confirmation are available in [Start.mp4](Start.mp4), where both modes were at the display limit. The main movie comes from the second pair in the reverse confirmation.

### Run from Xcode or Terminal

* Use Xcode 16.4 or compatible on a Mac with Metal. The app targets iOS/iPadOS 16+ and macOS 13+. Use a physical 120 Hz ProMotion screen to test the ceiling. Sign with a development team for physical iOS builds. The signing profile on the attached iPad has a limited lifetime.
* Run `./build.sh mac`, `./build.sh ios` or `./build.sh sim`. The iOS terminal builds skip signing. Set LAB_BUILD to an absolute directory to change the derived data location.
* On a paired, unlocked physical device, install the signed iOS build first. Export DEVICE as the identifier from `xcrun devicectl list devices`. Use a fresh run name for each experiment. The helper relaunches Level Lab. Its files go into its own Documents/Trials directory. In the terminal examples below, wait until the named run ends and any movie has finished saving before fetching it.
* Ordinary play and **Run A/B** need no Mac. The foreground app disables idle sleep while visible. Leave the app to return to the system's usual Auto-Lock behavior. Distribution does not require a change to passcode or accessibility settings.

```sh
PACE_SWEEP=1 ./tether.sh launch survey1 736,864,992,1120,800,928,1056,1184
./tether.sh fetch survey1
PACE_CLIP=1 ./tether.sh launch test1 992
./tether.sh fetch test1
PACE_REVERSE=1 PACE_CLIP=1 ./tether.sh launch test2 992
./tether.sh fetch test2
```

Grids are comma-separated widths divisible by 16. For a 4K output add PACE_WIDTH=3840. PACE_SECONDS sets the measured duration of each block from 2 to 10 seconds. A sweep alternates AB and BA by grid and uses 0.8 seconds of warm-up followed by 2.25 measured seconds per mode by default. The regular test alternates ABBA and BAAB with 1.05 seconds of warm-up followed by four seconds per block. PACE_CLIP exports the first 2.5 seconds of each mode's first block at the first grid, after all live timing has ended.

To put the iPhone replay on your own connected iOS device, copy it into Level Lab and relaunch the app.

```sh
xcrun devicectl device copy to --device "$DEVICE" --domain-type appDataContainer --domain-identifier org.hyperblur.LevelPace --source Replay.mp4 --destination Documents/Replay.mp4
```

### Audit the phone experiments

The following sessions each used a physical iPhone 16 Pro through Firebase Test Lab. All named workloads appear in the viewer. The app requested 120 Hz in every case. Order was adapted after the initial survey as described in [protocol.md](protocol.md). The numbers are descriptive for these runs. They do not form a random sample of phones.

| Folder | Compile switches after PHONE_LAB | Matrix ID |
|---|---|---|
| survey | SURVEY | 8093659298039634135 |
| validate | VALIDATE RECORD_TRACE | 6995515104106415318 |
| reverse | REVERSE RECORD_TRACE | 7846406556590621301 |
| hd | HD | 6753593983302968349 |
| field | FIELD RECORD_TRACE | 4961171315574456346 |
| flip | FIELD FLIP RECORD_TRACE | 6848988416402339349 |
| light | LIGHT RECORD_TRACE | 8669811179007204647 |
| confirm | CONFIRM RECORD_TRACE | 8409456789481043515 |
| warmed | WARMED RECORD_TRACE | 7074194006671951802 |

For another cloud run use a copy, an authorized Firebase project, an Apple Development signing identity and the gcloud CLI. Test Lab charges may apply. Pick an available ProMotion device if the catalog changes. The scripts refuse to reuse a lab log name. The script exports the app's own logs and movies. Firebase screen recording is off.

```sh
./phone.sh PROJECT fresh 'WARMED RECORD_TRACE'
./fetch.sh fresh
python3 -B analyze.py Results/fresh
```

The corresponding Archive subfolders hold the original app source for each campaign, including experimental diagnostic builds. To reproduce a historical binary, copy the matching folder over Source/App in a scratch copy of the project. Shared artwork and the project file live in Source. Only the app needs Xcode. The data checks and HTML generation use Python 3. Movie assembly also needs Pillow, ffmpeg, ffprobe and the macOS Menlo and Arial fonts. The optional viewer checks use Python Playwright and Google Chrome.

```sh
python3 -B report.py
python3 -B report.py --ipad
python3 -B movie.py Results/warmed Replay.mp4
python3 -B movie.py Results/confirm Start.mp4
python3 -B tools/test_viewer.py
python3 -B tools/test_viewer.py --ipad
```
For the iPad movie use `python3 -B movie.py Pad/padA iPadReplay.mp4`. The app can show both movies from its Documents directory on a landscape iPad. Install iPadReplay.mp4 with the same copy command as Replay.mp4, changing both filenames.

An independent check in `tools/verify.py` reads the raw CSV data to verify the two headline comparisons and the long-gap outcome of every included block. Run it with Python 3 and assertions enabled.
