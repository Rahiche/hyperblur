# Light Run on a physical iPhone 16 Pro

This is one Firebase Test Lab device running iOS 18.3. The scene and both BGRA8 filter outputs are 1920×1080 with clamped boundaries at strength 32. The glass composite is 1355×762. All bubbles use the same filtered image. Timings come from the sample's own dedicated blur command buffer. On successful completion, subtract Metal’s GPU start time from its GPU end time and multiply by 1,000 to obtain milliseconds. The scene, UI and composite are separate commands. This elapsed duration is neither total GPU utilization nor end-to-end latency.

| Test | Bubbles | Samples per method | HyperBlur median / p95 ms | MPS median / p95 ms | Median time saved |
|---|---:|---:|---:|---:|---:|
| Continuous | 24 | 720 | 0.544 / 0.809 | 0.761 / 1.057 | 28.5% |
| Continuous | 100 | 720 | 0.551 / 0.808 | 0.741 / 0.996 | 25.6% |
| Interleaved | 24 | 180 | 0.548 / 0.678 | 0.745 / 1.063 | 26.5% |
| Interleaved | 100 | 180 | 0.522 / 0.691 | 0.728 / 1.029 | 28.3% |

Four runs per method and bubble count in continuous mode. Each 240-frame block drops 60 warmups. Adjacent blocks replay the same source poses, changing the starting method across pairs. Two additional blocks per bubble count alternate the method within pairs and reverse their order every pair. Both methods use the same source pose within a pair. Every measured row has a successful GPU timestamp. Continuous block median savings were 24.0–37.0% with 24 bubbles and 16.5–31.1% with 100.

Use presentation timestamps separately. The first continuous block (MPS, 24 bubbles) averaged 79.84 fps, while the remaining 15 blocks each averaged 119.98 fps. The first block had regular intervals of two refresh slots even though blur duration was far below the frame budget. We retained this phase in the CSV and aggregate, but cannot attribute its lower startup cadence to the blur. The median block FPS for both was 119.98. This run alone supports a blur-time advantage only.

## Replay

Run `python3 single.py iphone.csv` here for grouped medians, nearest-rank p95, worst times, block medians and the continuous pooled FPS. It checks the source poses and GPU measurements for each pair. Use Python 3.10 or newer.

To build from the adjacent original Light Run delivery, copy `../../Glass Harbor 120/Source` to a fresh location, then apply `git apply /absolute/path/to/probe.patch` there. Do not patch the interactive copy. Open Examples/Glass/GlassHarbor.xcodeproj. For macOS Release, set GLASS_FRAMES to a new absolute file path and keep the window visible. For the iOS Release scheme, add HARBOR_GAME_LOOP and HARBOR_REFRESH_PROBE to Swift active compilation conditions, set INFOPLIST_FILE to the included game.plist with generated Info.plist enabled, sign for your own device and run the Firebase Game Loop. The iOS build writes GameLoopResults/frames.csv. The recording path is disabled. Results depend on the device, load and thermal state. See also the separate stress test and edge measurements.
