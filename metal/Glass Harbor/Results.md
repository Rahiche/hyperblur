# Glass Harbor · film edition

Open **Glass Harbor.app** on this Mac. Click the title between the arrows for *Cosmos Laundromat* or *Sintel*. **Open video** accepts your own SDR movie. You can pause, switch filters, add or drag bubbles, change strength and run **Compare A/B**. The [Xcode project](Source/Examples/Glass/GlassHarbor.xcodeproj) comes from [main at 49d21fe](https://github.com/Rahiche/HyperBlurMetal/tree/49d21fe/Examples/Glass). Select Glass Harbor iOS for a phone and configure your own signing.

## During recording

[Mac recording](GlassHarbor-Mac.mp4) · [Mac samples](Mac.csv) · [iPhone recording](GlassHarbor-iPhone.mp4) · [iPhone samples](iPhone.csv)

Both recordings show strength 32 on a Mac M3 running macOS 26.3 or a physical iPhone 16 Pro on iOS 18.3 in Firebase Test Lab. The two comparisons use 24 bubbles. The scene increases to 100 after both comparisons finish. Each row reports median and p95 blur GPU milliseconds over 60 matched pairs, excluding six warmup pairs. Percentages use the unrounded medians.

| Device | Film | HyperBlur | MPS | HyperBlur p95 | MPS p95 | Time saved |
|---|---|---:|---:|---:|---:|---:|
| iPhone | Sintel | 2.153 | 3.287 | 2.486 | 3.617 | 34.5% |
| iPhone | Cosmos Laundromat | 0.615 | 1.009 | 0.780 | 1.172 | 39.1% |
| Mac | Sintel | 1.247 | 1.494 | 3.584 | 3.904 | 16.6% |
| Mac | Cosmos Laundromat | 0.466 | 0.694 | 1.994 | 2.419 | 32.9% |

*Sintel* is 4096×1744 at 24 fps. *Cosmos Laundromat* is 2048×858 at 24 fps. Both produce full-resolution clamped BGRA8 output. The HUD times only the blur command. FPS tracks completed composites. These are single takes under recording load. Individual times vary with scheduling, hardware and concurrent work.

The local videos show 19 seconds from the original 1600×900 Metal captures. The GitHub previews are compressed 720p versions. The app controls were driven by the included script. All the timings came from completed GPU work.

Film excerpts and the film imagery in the poster and videos are from Blender Foundation under [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/). See [credits, original frames and changes](FilmCredits.md) and the [example guide](Source/Examples/Glass/README.md).
