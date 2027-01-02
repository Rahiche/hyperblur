# Glass Harbor

Tap the film title to switch from the rooftop flight in *Sintel* to the pink forest in *Cosmos Laundromat*. Drag two bubbles together, pause the movie and try Apple MPS and HyperBlur. Both filters see the same source pixels. The glass shader bends the sharp image at the rim and samples one shared blurred image for the frost, even with 100 bubbles.

[Watch on iPhone 16 Pro](https://cdn.jsdelivr.net/gh/Rahiche/HyperBlurMetal@e48c8b7/Examples/Glass/Preview/GlassHarbor-iPhone.mp4) · [Watch on Mac M3](https://cdn.jsdelivr.net/gh/Rahiche/HyperBlurMetal@e48c8b7/Examples/Glass/Preview/GlassHarbor-Mac.mp4)

The Watch links stream the GitHub files through jsDelivr. Download directly from GitHub for [iPhone](https://raw.githubusercontent.com/Rahiche/HyperBlurMetal/main/Examples/Glass/Preview/GlassHarbor-iPhone.mp4) or [Mac](https://raw.githubusercontent.com/Rahiche/HyperBlurMetal/main/Examples/Glass/Preview/GlassHarbor-Mac.mp4).

Both silent excerpts play offline at 24 fps. *Sintel* runs at 4096×1744 and *Cosmos Laundromat* at 2048×858. The app keeps the original frame sizes for both filters and crops only the presentation. [Film credits, source frames and edits](Media/FilmCredits.md) · [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/)

## Run the example

Clone the repository's main branch. The Xcode project uses the local Swift package two directories above it. The example, artwork and movies are outside the library target.

```sh
git clone https://github.com/Rahiche/HyperBlurMetal.git
cd HyperBlurMetal/Examples/Glass
open GlassHarbor.xcodeproj
```

- **iPhone or iPad** — Select **Glass Harbor iOS** and your device. Under Signing & Capabilities, choose your team and a unique bundle identifier. Run on iOS 15 or newer.
- **Mac** — Select **Glass Harbor** and My Mac. Run on Apple silicon with macOS 13 or newer.
- Use a recent Xcode with Swift 5.9 or later. The app needs an Apple family 4 or newer Metal GPU and support for HEVC Main 10, plus enough memory for 4K video decoding and several full-size textures. The simulator supports visual testing only. For timing, use a Release build on hardware with Metal validation and frame capture disabled.

## Try it

Tap or click an empty spot to add a bubble and drag to move it. At the 100-bubble limit the new one replaces the last one. Tap the count for presets from 12 to 100. The strength control cycles through 16, 32 and 64 source pixels. Pause to inspect the same frame with either filter.

**Open video** loads a local movie with AVFoundation. Use a short, unprotected SDR clip, ideally H.264 or HEVC up to 4K. Playback is silent and center-cropped. The app converts the first video track to BGRA8 and loops it. Tap **Your video** to return to *Sintel*.

## Read the numbers

- **Blur GPU** shows the median of up to 30 recent completed blur commands for the selected filter. **Last blur** holds the reading while paused. The timer is `gpuEndTime - gpuStartTime` on a dedicated Metal command buffer. It excludes decoding, copying the source, rendering the glass and controls, encoding the movie and presentation.
- **Render** counts completed composite commands per second over a rolling one-second window. The renderer targets 60 fps. The films supply 24 new frames per second. The bubbles can move between video frames using the existing blurred texture. Actual screen refresh and encoded movie cadence can differ.
- **Source** gives the decoded texture dimensions. Both filters read and write private full-size `.bgra8Unorm` textures with clamped edges. MPS sigma and HyperBlur strength use the same numeric value. HyperBlur approximates the softness of a Gaussian. The two images can differ.
- **Compare A/B** holds each decoded frame across two draws and alternates which filter goes first. It discards six warmup pairs, then calculates each median over 60 matched pairs. The percentage is `100 × (1 − HyperBlur / MPS)` using unrounded medians. **Last A/B** shows HyperBlur first and MPS second. Changing strength or source clears it. Each ordinary video frame pays for one filter, independent of the bubble count.

## Recorded runs

Each recording starts on *Sintel*, switches filters, runs **Compare A/B** and drags a bubble. It then switches to *Cosmos Laundromat*, repeats the comparison and finishes with 100 bubbles. Both comparisons use strength 32 and 24 bubbles. The recorder copied the actual 1600×900 Metal presentation including the live readouts. The linked 720p H.264 exports show the first 19 seconds of those takes. They use a fixed 60 fps timeline, so frames may repeat when the app ran more slowly.

Each row reports median and p95 blur GPU time in milliseconds over 60 matched source frames after six warmup pairs. The p95 uses nearest rank. The percentage uses the unrounded medians.

| Device | Film | HyperBlur | MPS | HyperBlur p95 | MPS p95 | Time saved |
|---|---|---:|---:|---:|---:|---:|
| iPhone | Sintel | 2.153 | 3.287 | 2.486 | 3.617 | 34.5% |
| iPhone | Cosmos Laundromat | 0.615 | 1.009 | 0.780 | 1.172 | 39.1% |
| Mac | Sintel | 1.247 | 1.494 | 3.584 | 3.904 | 16.6% |
| Mac | Cosmos Laundromat | 0.466 | 0.694 | 1.994 | 2.419 | 32.9% |

[Physical iPhone 16 Pro · iOS 18.3 · CSV](Measurements/iPhone.csv) · [Mac · Apple M3 · macOS 26.3 · CSV](Measurements/Mac.csv)

The figures cover only the blur during recording. The Mac showed occasional longer GPU times, visible in its p95 column. Video decode, compositing and capture can compete for GPU resources. These runs describe these devices under this load. They do not predict a frame-rate increase. See the [separate lab measurements](../../README.md#performance-scope) for the standalone M3 filter test.

## Reproduce and inspect

Choose the same clip, strength and bubble count. Let playback settle, then tap **Compare A/B** several times. Test your own scene under similar thermal conditions. On macOS, set the `GLASS_RECORD` environment variable in the Run scheme to a new absolute MP4 file path for a scripted take. The app saves a matching CSV beside the movie if that path is unused, then quits. Remove that variable to resume interactive use.

For the phone recording we used an opt-in [Firebase Test Lab Game Loop](https://firebase.google.com/docs/test-lab/ios/run-game-loop-test) build. It defines `HARBOR_GAME_LOOP` for the iOS app and registers `firebase-game-loop` as a URL scheme. Only that build responds to the test launch URL and writes a silent capture and CSV under `Documents/GameLoopResults`. An ordinary build needs no cloud service.

To check the measurement order, stale sample rejection, drag behavior and 100-bubble tile lists, plus both movies’ frame counts, dimensions, loop boundaries and controls, run from this folder on a Mac.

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
