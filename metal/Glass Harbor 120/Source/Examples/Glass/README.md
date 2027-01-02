# Glass Harbor 120

**Light Run** starts at a target of 120 fps. Every ordinary draw creates a new 1920×1080 image in Metal, applies the selected blur to that whole image and renders the glass. All bubbles share the same blurred texture. The final window or phone view is cropped to fill and sized independently of the blur.

## Try it

1. Open [GlassHarbor.xcodeproj](GlassHarbor.xcodeproj). Keep the package at the root of this folder tree. Pick **Glass Harbor** for an Apple silicon Mac running macOS 13 or later. Pick **Glass Harbor iOS** for iOS 15 or later, choose a signing team and run a Release build on a physical device.
2. For full speed, use a 120 Hz display or ProMotion iPhone. Turn off GPU capture and Metal validation when timing. On iOS the app includes the high refresh opt-in in [Refresh.plist](App/Refresh.plist). The system still chooses the actual rate. Display settings, low power, other work and temperature can affect it.
3. Tap **30**, **60** or **120**. The highlighted number is the target. **Display** is the rate delivered to the display over the last second. **P95 gap** measures long frame intervals. A steady 120 fps yields about 8.33 ms, 60 fps about 16.67 ms. On wider layouts, orange bars show intervals over 1.45 times the available frame budget. The app shows **Render** for GPU completions until enough display timestamps arrive. The simulator does not report display timings.
4. To see the motion difference on a 60 Hz panel, select **½×** speed and compare **30** and **60**. Tap the speed control to cycle through **1×**, **2×** and **½×**. Speed changes scene time independently of the requested refresh.
5. Tap an empty spot to add a bubble or drag one to move it. Tap the bubble count to try up to 100. The strength cycles through 16, 32 and 64 source pixels. Pause freezes the scene. The view can still draw the readouts.
6. Tap the title or an arrow for *Sintel*, *Cosmos Laundromat* or *Light Run*. The films are silent 24 fps excerpts at normal speed. Their backgrounds advance at the source cadence while the glass moves independently. **Open video** accepts your own unprotected SDR video. See the [film credits](Media/FilmCredits.md).

**Blur GPU** is the recent median of completed blur command times. **Compare A/B** holds a source frame for two draws, switches the order of the two filters on successive pairs, drops six warmup pairs and reports the median over 60 pairs. This deliberately halves the rate of new scene images during comparison. For a smoothness test, use one filter and let the comparison finish.

## Measure screen delivery

The app takes differences between positive [Metal presentation timestamps](https://developer.apple.com/documentation/metal/mtldrawable/presentedtime). It uses the target time of [CADisplayLink](https://developer.apple.com/documentation/quartzcore/optimizing-iphone-and-ipad-apps-to-support-promotion-displays) for animation on iOS and macOS 14 or later. On macOS 13 it uses the standard MTKView loop. A worker draws the overlay from an immutable snapshot so text rendering can finish without blocking the next frame.

From this folder on a Mac, the following commands write a CSV to a new temporary directory. Keep the test window visible throughout. With GLASS_FRAMES set the app runs six scripted segments and exits. Each segment warms up for one second, then measures for five seconds. The script reports elapsed time between the first and last displayed samples, using all intervening intervals.

```sh
work=$(mktemp -d)
xcodebuild -project GlassHarbor.xcodeproj -scheme 'Glass Harbor' -configuration Release -destination 'platform=macOS,arch=arm64' -derivedDataPath "$work/build" build
GLASS_FRAMES="$work/frames.csv" "$work/build/Build/Products/Release/Glass Harbor.app/Contents/MacOS/Glass Harbor"
python3 Checks/pace.py "$work/frames.csv"
```

The physical phone test used the same stages with the iOS build flags `HARBOR_GAME_LOOP HARBOR_REFRESH_PROBE`, the `firebase-game-loop` launch URL scheme and the `firebase-game-loop-complete` query scheme. It writes `Documents/GameLoopResults/frames.csv` using [Firebase Game Loop](https://firebase.google.com/docs/test-lab/ios/run-game-loop-test). It uses a 16:9 view and no video recorder. Normal interactive use needs no cloud service.

## Reproduce the offscreen test and 120 fps export

Run these commands from the example folder. The test uses the same shaders and a single command buffer per frame. It waits for completion, excluding presentation and the live overlay. The second parameter is the start time in seconds. Add `--mps` to choose Apple MPS. The export sends BGRA pixels to FFmpeg at fixed simulation steps, independent of wall time.

```sh
work=$(mktemp -d)
Checks/speed.sh 600 1 > "$work/24.csv"
Checks/speed.sh 600 1 --hundred > "$work/100.csv"
Checks/speed.sh 1200 0 --export | ffmpeg -f rawvideo -pixel_format bgra -video_size 1920x1080 -framerate 120 -i - -an -c:v libx264 -pix_fmt yuv420p -crf 15 -movflags +faststart "$work/LightRun-120.mp4"
```

## Check the controls, frame timing and film loops

```sh
work=$(mktemp -d)
xcrun swiftc App/Measure.swift App/Field.swift Checks/GlassChecks.swift -o "$work/check"
"$work/check"
xcrun swiftc App/Movie.swift App/Measure.swift App/Instruments.swift Checks/FilmChecks.swift -o "$work/films"
"$work/films"
```

## Credits

[MIT](../../LICENSE) covers the example code. The film excerpts and film imagery in the recordings and preview are credited separately under [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/). See [FilmCredits.md](Media/FilmCredits.md) for the precise frame ranges, edits and sources.

- *Sintel*, directed by Colin Levy. © copyright Blender Foundation | [durian.blender.org](https://durian.blender.org/sharing/)
- *Cosmos Laundromat*, directed by Mathieu Auvray. (CC) Blender Foundation | [gooseberry.blender.org](https://gooseberry.blender.org/license/)
