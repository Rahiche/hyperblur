# Native Metal video probe

This isolates GPU work on changing video. It uses AVAssetReader to decode the same [128-frame H.264 reel](../gles/reel.mp4) as the Android study. Both planes of each 1920×1080 video-range BT.709 frame are exposed to Metal through CVMetalTextureCache. No previous or future frame, known transition or motion vector enters the blur. The iOS host uses UIKit. It writes a JSON report and calls the Firebase completion URL.

## Reproduce

Run from the repo root with Xcode installed. The iOS project generator uses the `xcodeproj` Ruby gem. The iOS build requires the device platform in Xcode Settings. Omit `--sign` for an unsigned compile check. For a signed build set `HB_DEVELOPMENT_TEAM` locally and use the paid developer account in Xcode. Automatic signing can register `org.hyperblur.hbVideo` and provision a development certificate. The archive stays outside the repository.

```sh
python3 -B benchmarks/ports/metal_video/build.py mac
python3 -B benchmarks/ports/metal_video/report.py benchmarks/results/metal-video/m3-*.json
python3 -B benchmarks/ports/metal_video/build.py ios --sign
gcloud firebase test ios run --project="$PROJECT" --type=game-loop \
  --app="$HOME/Library/Caches/HyperBlur/hb_video/video.ipa" \
  --device=model=iphone16pro,version=18.3,locale=en,orientation=landscape \
  --timeout=10m --no-record-video --results-dir="metal-video-$(date +%s)"
python3 -B benchmarks/ports/metal_video/report.py /path/to/metal.json
```

Check the available device versions in your project first. Fetch `Documents/GameLoopResults/metal.json` from the test artifacts. Check for a complete report even if the job status is successful.

## Protocol

Each decoded frame is shared by every method in randomized order. Three decodes each use 16 warmup and 112 measured frames. Each measurement waits for one command buffer to finish and records its GPU end minus start in microseconds. The first eleven times are full renders in the order of `methods`. The following ten are independent preparation runs in the same order, skipping clear. Preparation covers any RGB staging, reduction and generation of all five filtered levels. Full renders repeat preparation and write every pixel of a 1920×1080 texture, including the background, fifty animated droplet pairs and rims. Clear skips filtering and retains the rims.

This measures GPU processing after texture acquisition. It excludes decode, CPU encoding, display presentation and readback. The output is offscreen. The reported time cannot be converted into live screen FPS or directly compared to Android wall-clock timings. Hardware clock changes, cache state and serialization may affect these short timings.

| Method | Work per interior 32×32 cell |
|---|---|
| rgbDense | Convert to full-size RGB8, then average 256 bilinear reads. |
| pairedDense | Pair 256 bilinear luma reads with chroma, converting each pair before averaging. |
| planes | Average 256 luma and 64 chroma bilinear reads at native plane sizes, then convert once. |
| thinY / thinUV / thinBoth | Reduce luma to 32 mirrored sites, chroma to a 16-site grid, or both. |
| lattice / laneGrid | Use a regular 4×4 lattice with one SIMD group or one thread per cell. |
| lane16 / lane32 | Use one thread per cell with the minimax permutation or its mirrored pair. |

All paths assume centered chroma and clamp at the source boundary. The order of clipping, averaging and rounding differs. In particular, the affine color transform commutes with averaging before clipping. That observation alone does not establish an exact RGB match.

A fourth decode compares every guarded RGB channel in the five stored levels with rgbDense. Each `quality` row stores frame, method index, absolute residual sum and peak, absolute first-difference residual sum and peak, and full-render peak. The temporal metric compares errors at fixed output coordinates. It includes the cuts. Frame zero uses zero as a placeholder. Full renders are checked at the first and last frame of each shot, with −1 elsewhere. The `effects` count checks how many pixels changed by more than two RGB levels between clear and rgbDense at those eight frames. This is a limited visual check on one reel.

## Full-scene composition controls

Build with `--cells` to compare compute and render passes. The signed app uses the same Test Lab command above. Save the first app before building the second if you need both archives. Run the standard report script on either JSON format.

```sh
python3 -B benchmarks/ports/metal_video/build.py mac --cells --output /tmp/hb-cells.json
python3 -B benchmarks/ports/metal_video/build.py ios --cells --sign
```

This build appends [cells.metal](cells.metal) and enables render-target use on the output texture for every method. Each row in `gpuUs` has fourteen **complete scene** timings in `methods` order. There are no preparation-only timings in this build. Compare within a session. All draws rebuild the blur from the current video frame except the clear control.

* `planes` runs the original compute draw. `triangle` keeps the same dense reduction and evaluates the pose per pixel in a fullscreen fragment shader.
* `cellPlanes` draws 50 disjoint four-vertex rectangles in one instanced call. The vertices compute the droplet offset, radius and depth. Every fragment in a rectangle uses those same values. The 10×5 rectangles cover the full frame including the unblurred background. `cellRGB`, `cellPaired`, `cell16` and `cellGrid` use the other reductions with that draw.
* `planeDraw` specializes the compute shader for direct decoder input. `boundedDraw` also skips pose evaluation wherever the original clip cannot reach. It still decodes and writes every background pixel. This bound is specific to the test animation.

On a fourth decode, each `pairs` row records frame index, draw index, maximum channel difference and number of changed RGBA channels against `planes`. These checks cover every output pixel on all 128 frames for `triangle`, `cellPlanes`, `planeDraw` and `boundedDraw`. The original eight comparisons against staged RGB remain available in `quality`. The report also checks that each matched draw preserves the same stored-level error statistics.
