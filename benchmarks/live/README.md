# Glass in Motion for macOS

This Flutter profile app imports the local HyperBlur package and runs with the macOS Metal renderer. Watch the [timestamped app captures](https://rahiche.github.io/hyperblur/demos.html?clip=live-orbit-full) or run it locally with Flutter, Xcode and Python 3.10+.

```sh
python3 -B benchmarks/live/build.py
python3 -B benchmarks/live/run.py play
```

Move the pointer to guide the largest droplet. Press 1, 2 or 3 for the neon skyline, the light trails and the mountains. Space cycles the four rendering methods. The default uses full-resolution input, spectral sampling and cubic drawing. The app builds into the user's Library/Caches/HyperBlur directory. The original WebGL demo uses a different rendering pipeline. These are native adaptations with a common blur width of 64 physical pixels, three procedural scenes and no photographic inputs.

## Morphing

Seventeen, forty or sixty-four particles move on periodic paths. Each particle has an anisotropic, rotating, three-lobed distance function. We blend nearby distances with a polynomial smooth minimum. Marching squares traces the boundary on a 3-unit grid in a 960×540 design space, resolving diagonal saddles using the center value. The same contour clips the blur, catches highlights, encloses suspended particles and defines a four-band lighting mesh. A neck develops when two drops approach and closes when they separate. This is an animated implicit surface. It does not solve fluid dynamics.

## Results on Apple M3

We ran the native macOS profile build with the Metal Impeller renderer. Each entry below reports Flutter raster duration in milliseconds, except the final column which is the UI stage of full input. Full input denotes the spectral layout with cubic drawing.

| App surface | Particles | Full input | Fitted | Shared Flutter | Separate Flutter | Full input UI |
|---|---:|---:|---:|---:|---:|---:|
| 1080p | 17 | 0.740 | 1.962 | 0.872 | 9.110 | 3.550 |
| 1080p | 40 | 0.785 | 1.905 | 0.934 | 16.623 | 4.374 |
| 1080p | 64 | 0.809 | 1.859 | 0.916 | 25.409 | 4.024 |
| 4K | 17 | 0.717 | 4.830 | 1.387 | 8.806 | 3.303 |
| 4K | 40 | 0.838 | 4.976 | 1.536 | 22.377 | 4.564 |
| 4K | 64 | 0.697 | 4.433 | 1.331 | 38.387 | 4.071 |

All three 4K scenes sustained approximately 60 Flutter frames/s with either full input or shared Flutter. The higher cost of separate filters reduced the estimate to 25.3 frames/s with 64 droplets. Fitted drawing cost more in this app, even though it performed well in a separate native Metal test. Compare only columns from the same experiment.

## Comparison

```sh
python3 -B benchmarks/live/run.py bench
python3 -B benchmarks/live/report.py
```

Keep the native window visible. On a smaller display the 4K backing surface extends beyond the physical screen. The runner rejects mismatched dimensions. On the test Mac the screen is 2880×1864 and the app uses DPR 2. The 4K test measures rendering a 3840×2160 window. It cannot establish 4K display scanout.

Every frame is generated once by [scenes.frag](scenes.frag) into a 1920×1080 or 3840×2160 RGBA image. The app displays that exact image with no texture rescaling. The recorder and benchmark validate the physical surface and source dimensions. No method uses a prior frame, reduced background capture or external video. The package still reduces the full input internally as part of the blur algorithm.

* **Full** uses `HyperBlurPipeline.processImage` with spectral sampling on the current physical-size image, protected edges and direct cubic reconstruction through `HyperBlurImage.fromField`.
* **Fitted** uses the same source, layout, clip and filter. It caches curvature-corrected half-cell knots for bilinear display.
* **Shared** uses one Flutter BackdropFilter clipped to exactly the same surface. This is the closest built-in control.
* **Individual** uses one Flutter BackdropFilter for each droplet's rectangular area of influence, inside the same outer surface. It does more work and can blur overlaps repeatedly. This is a scaling example, with different compositing semantics. Do not quote the ratio to this case as the advantage over all Flutter blur.

Every configuration includes the animated scene, particle paths, lighting, and labels. All methods follow the same elapsed-time animation. Three shuffled repetitions per combination use 20 warmup and 80 measured frames in a continuous profile process at each size. We report the median of three run medians and the median of three nearest-rank p95s. Frame rate estimates use the first and last Flutter vsync timestamps of each 80-frame window. They measure app timing, excluding video export. They do not count unique presentations on the display. FrameTiming raster duration also differs from GPU execution time. Inspect the [raw timing records](../results/live) for variability.

## Real-time video export

With FFmpeg including libx264 and sufficient temporary storage (up to 16 GB of raw frames per clip), run the following commands. They replace the corresponding recordings and measurements. Successful exports remove their own raw frame files.

```sh
python3 -B benchmarks/live/run.py record
python3 -B benchmarks/live/run.py record --scene drift --method individual
python3 -B benchmarks/video/catalog.py
python3 -B benchmarks/video/catalog.py --check --decode
```

The recorder runs the animation from Flutter's tick clock, starts at 0.8 seconds, and requests up to three outstanding image readbacks from the app's own repaint boundary. It never records the desktop. Each eight-second clip uses the actual frame timestamps, with a hold of the most recent recorded frame in each 1/60 second output slot. The first available frame fills any leading gap. A missed readback stays visible as a hold. Files are silent H.264, encoded after capture. Matching playback durations do not imply matching frame rates. The gallery shows the number of source timestamps used. Capture metadata includes the minimum and maximum number of closed contours observed, which includes holes and can differ from the number of drops.
