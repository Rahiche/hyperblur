# Review gallery

The [gallery](https://rahiche.github.io/hyperblur/demos.html) contains offline renders and [timestamped native app recordings](../live/README.md). Clips 1–26 use revision 7ef31f1. Clips 27–32 compare the original layout with spectral sampling, cached cubic reconstruction and fitted knots on the same scenes. The first 32 silent H.264 pairs have 240 frames at 30 fps. Pairs 33–36 use 480 playback slots with real-time frame holds. Run the [macOS recorder](../live/README.md) to regenerate those pairs. Pair 37 uses the [eight-level recorder](../focus/README.md) with the same real-time playback convention. Pairs 38–39 use the same recorder with `--families` or `--material` for continuously changing blur. Pairs 40–41 show shuffled and minimax sampling. Pairs 42–43 show local reuse and fresh dense rendering behind pulsing lights. Pairs 44–47 show a horizontal pan with nearest alignment, conditional midpoint, linear interpolation and a fresh dense blur. Midpoint and linear use the updated first-pass implementation. Nearest and fresh use the same algorithms at commit 7e93137. The gallery streams pairs 38–47 directly from [the GitHub repository](../results/focus/video). Both 1920×1080 and 3840×2160 are rendered directly. Two 1376×768 photographs are scaled as scene inputs. Compression and display scaling can hide or introduce artifacts. Use the numerical benchmarks for quality and performance claims.

On macOS with Xcode, the Metal toolchain, Flutter, Python 3, FFmpeg (libx264 and drawtext) and ffprobe, run from the repository root.

```sh
python3 benchmarks/video/record.py
python3 benchmarks/video/record_flutter.py
python3 benchmarks/video/catalog.py
python3 benchmarks/video/catalog.py --check --decode
```

The first command builds the offscreen Metal renderer. The second builds a temporary macOS profile app and captures the package widgets on a 960×540 logical canvas at pixel ratios 2 and 4. Keep the app visible during capture. Both scripts support `--skip-existing`, `--size` and `--case`. See `--help` for choices. Render the 1080p copy to refresh each poster. The catalog check probes dimensions, timing and frame counts. The optional decode pass checks every stream for errors and checks for motion.

Review marks are stored in the viewer's browser. For reliable seeking, serve the docs directory with HTTP byte ranges enabled.
