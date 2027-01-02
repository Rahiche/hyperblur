# Weave on Apple GPUs

See the [end-to-end Flutter comparison](IMPELLER.md) for an experimental Apple tile shader that runs on fresh Flutter frames, including final composition and the Core Animation handoff.

**A tile shader cut GPU time to produce a moving 4K blur texture by 46% on an Apple M3.** The control renders the same moving image, generates fresh mipmaps in Metal and uses the same Weave reconstruction. Both paths send a 121×69 texture to a running Flutter app. The gain depends on owning the render pass. For an ordinary Flutter `ui.Image`, [Weave Live](LIVE.md) still had the best whole-frame median in the separate animated city test below.

To try it, launch the [Flutter lab](#reproduce) and click **Metal lab**. The lab pans a snapshot of the chosen scene. Switch between On chip, Direct pan, SIMD and Mipmaps. The rolling figure is GPU time through the small texture, in milliseconds. To see the fine patterns, use **← Back**, select **Test flicker** and enter the lab again.

## What the GPU does

The [Metal kernels](architecture/tiles.metal) cover every source pixel. The [encoder](architecture/AppleTiles.swift) gives the render pass 32×32 tiles. A tile shader can read the color values in local tile memory before the GPU stores the render target. [Apple’s tile shading guide](https://developer.apple.com/videos/play/tech-talks/604/)

* **On chip** splits each tile into eight SIMD groups of 32 lanes. Each lane reads four pixels. Each group reduces 128 pixels with `simd_sum`. Eight sums occupy 128 bytes of threadgroup memory. After one barrier the first group computes the mean and one lane writes it. A memoryless attachment lets the GPU discard the full-resolution intermediate. [Apple’s SIMD reduction example](https://developer.apple.com/videos/play/tech-talks/10858/?time=747)
* **Store and reduce** does the same work and keeps the full image available for other draws. This isolates the cost of retaining that image. The one-group version tests doing more serial work per lane.
* **SIMD** runs a compute pass over an already stored texture. A linear texture sample at the junction of four texels averages a 2×2 square. Each of 32 lanes reads eight disjoint squares. Together they cover 1,024 pixels. The integer-read control visits each pixel individually.
* **Direct pan** maps those squares straight into the input texture. It saves the producer pass when the only operation is an integer pan. The test wraps the translation and clamps the viewport before applying the shift. This shortcut requires an existing texture with even dimensions.
* **Mipmaps** stores the translated image and builds four mip levels in Metal. Reading the junction of four 16×16 averages at level 4 integrates the same 32×32 tile. The ordinary Flutter path can reuse a pyramid already produced by the engine.

All variants use one guard tile per side, RGBA16Float means and the same 24 bilinear reads per output knot at σ64. The final grid is one sample wider and taller than the visible tile count. A bilinear expansion puts its first sample at the top left corner. The lab preallocates the different variants for switching. It does not measure peak memory or power.

## Live Flutter texture test

Flutter 3.47.5 in profile mode, Impeller Metal, macOS 26.3, Apple M3, 3840×2160, opaque SDR. The device reported support for Apple GPU family 9 and a 32-lane compute width. The runner checks capabilities at runtime. This study covers a single device. [GPU families](https://developer.apple.com/documentation/metal/mtlgpufamily), [Threadgroup sizing](https://developer.apple.com/documentation/metal/creating-threads-and-threadgroups)

| Moving 4K source | GPU to texture, ms | GPU p95, ms | Dart call, ms | GPU wins vs mipmaps |
|---|---:|---:|---:|---:|
| Mipmaps | 2.909 | 3.088 | 4.685 | — |
| SIMD | 1.711 | 2.613 | 3.722 | 565/576 |
| On chip | **1.561** | 2.782 | 3.830 | 563/576 |
| Direct pan only | **1.488** | 1.685 | 3.082 | 576/576 |

[Flutter](architecture/tiles.dart) creates the city once and uploads it before timing. Every tick requests one new texture. [Swift](architecture/Output.swift) writes directly to a pooled BGRA pixel buffer and signals Flutter. Metal timestamps bracket one command buffer. The Dart stopwatch includes the method channel, native work, GPU wait and texture notification. The call took 18% less time with the tile shader. Flutter expansion, final composition and display latency fall outside both timers.

Three launches each ran three rounds of 64 positions. Methods ran in shuffled order at each position after 12 warmups per method per round. The table takes the median of the round medians in each launch and then the median across launches. The same aggregation applies to round p95s. On-chip GPU medians were 2.148, 1.551 and 1.561 ms. Flutter fetched all 2,736 submitted textures including warmups. This count cannot establish how many frames reached the display.

## Isolating the hardware cost

The same Flutter app also ran a sustained native throughput test. Each Metal command buffer contains four shifted frames. The GPU duration is divided by four. Three launches each ran three rounds, with eight warmup and 48 timed batches per method per round. In the full-output trial Metal also expanded every result to a full-resolution RGBA8 target. These times describe a different workload from the tick-paced test above.

| 4K method | To grid, ms | Expanded, ms |
|---|---:|---:|
| Mipmaps | 0.812 | 0.991 |
| Integer reads and SIMD | 0.620 | 0.788 |
| Linear samples and SIMD | 0.612 | 0.781 |
| Store and reduce | 0.522 | 0.691 |
| On chip, one SIMD group | 0.433 | 0.602 |
| On chip, eight SIMD groups | **0.398** | **0.572** |
| Direct pan only | 0.354 | 0.532 |

Eliminating the store saved 0.119 ms with full expansion. Using eight groups saved another 0.030 ms relative to the single-group memoryless version. The eight-group version beat the mipmap control in all 432 paired 4K batches for each output size. One 1080p launch gave 0.261 ms expanded vs 0.367 ms, winning 129/144 batches.

## Flutter shaders on a freshly animated scene

These are separate [live tests](LIVE.md#how-timing-works) of the public Weave pipeline and experimental Dart shaders. Each method renders the city anew every frame in Flutter. This workload includes the expensive source shader and snapshot. The tile shader needs access inside the producer render pass and cannot be dropped into the ordinary Flutter shader API. The follow-up [Impeller study](IMPELLER.md) compares these paths with on-chip reduction inside the Flutter render pass.

| 4K city, ms | Weave Live | Paired sampler | Minimax | Flutter blur |
|---|---:|---:|---:|---:|
| Whole GPU span | **14.436** | 14.591 | 14.745 | 14.587 |
| Build start to GPU finish | **15.542** | 15.615 | 15.654 | 15.656 |
| GPU after source | 1.175 | **1.131** | 1.542 | 1.377 |
| Flutter raster | 2.405 | 2.844 | **2.024** | 2.784 |

* **Paired sampler** uses a detail of the installed Impeller version. An [explicit linear sampler on a diagnostic texture](architecture/lanes.dart) survives when the engine substitutes its automatic filter input. That allows 24 hardware-filtered lookups in place of 96 explicit texture reads. It won post-source GPU time against Weave Live in 164/180 blocks and whole GPU time in 87/180. Raster time also increased. This undocumented behavior stays in the lab.
* **Quad sharing** gives each lane of a 2×2 fragment quad 49 cells of a padded 14×14 footprint. Neighboring outputs overlap. The [shader](architecture/lanes.frag) uses horizontal and vertical derivatives of partial sums to exchange contributions. One separate launch measured 1.373 ms after the source vs 2.033 ms with independent 12×12 filters and 1.189 ms with Weave Live. The shared and independent outputs matched byte for byte on all six stills. This experiment assumes Metal quad alignment, at least five mip levels, widths divisible by 32 and heights divisible by 16.

The four-method table uses three launches, three rounds per launch and 80 retained frames per method per round. All 180 shuffled four-frame blocks matched. Weave Live won whole GPU time against Minimax in 129/180 and against Flutter in 116/180. The post-source estimate assumes the first four command buffers belong to source creation. These GPU spans include gaps between buffers. Lower GPU time alone does not establish higher frame rate. The package defaults are unchanged.

## Quality and motion

All native variants measured 162 pixels across the 10–90% edge at σ64. For the 4K suite with four rendered scenes and two native 1376×768 photos, the eight-group output reached at least 52.06 dB PSNR. Its worst channel error was 3.73/255 vs a clamped, 4σ Gaussian. The CPU check translates the original by 17 and 3 pixels, replicates the edges and sums every 32×32 block including guards with integer arithmetic. The largest absolute error of any on-chip mean was 0.1182/255. Repeated RGBA8 mip averaging reached 1.0105/255.

The native motion test [tracks interior pixels](architecture/TileStudy.swift) every eight pixels through 32 integer shifts on four [fine patterns](probe.frag). These include both sparse masks, single-pixel checks, lines and diagonals. At 720p and 4K the largest frame-to-frame changes per pattern for the eight-group method were **0, 0, 0, 1** in 8-bit channel units. The paired and quad shaders also stayed within one step in the separate 720p Flutter test. The native checks use Metal-expanded output before Flutter composition. They cover integer translation and leave fractional motion, transparency, other hardware and other blur radii untested.

## A second hardware target

For a future Android run, the first candidate is the Qualcomm Vulkan box filter. A native implementation could cover each 32×32 tile with nonoverlapping box samples and keep the same corner filter. Query `textureBoxFilter` and `maxBoxFilterBlockSize` before selecting a footprint. The device might require several smaller boxes. The CPU mean check and matched timing above would test precision and throughput. No compatible Android GPU was available in this run. [Vulkan image processing features](https://docs.vulkan.org/refpages/latest/refpages/source/VkPhysicalDeviceImageProcessingFeaturesQCOM.html), [Vulkan box filter limits](https://docs.vulkan.org/refpages/latest/refpages/source/VkPhysicalDeviceImageProcessingPropertiesQCOM.html)

## Reproduce

Check the [archived measurements](../results/weave/architecture) from the repository root with Python 3.10 or newer. This checks sample pairing, frame counts, image scores and motion limits using the standard library. Regenerating the image scores requires NumPy, SciPy and Pillow. The archive contains the timing records and quality summaries. The runner saves full captures locally under `build/weave`.

```sh
python3 -B benchmarks/weave/verify_architecture.py
```

To run on compatible Apple silicon with Flutter and Xcode, use the following commands. Close the preview before measuring.

```sh
lab=benchmarks/weave/run.py
python3 "$lab" build
python3 "$lab" play --width 1920
```

Use the same shell for new measurements. Each timed run uses the default three rounds.

```sh
for seed in 812 204 548
do
  python3 "$lab" present --width 3840 --samples 64 --seed "$seed" --name "present-$seed"
  python3 "$lab" tiles --width 3840 --samples 48 --seed "$seed" --name "tiles-$seed"
  python3 "$lab" live --width 3840 --methods stable,pair,minimax,engine \
    --paired --metal --samples 80 --seed "$seed" --name "live-$seed"
done
python3 "$lab" tiles --width 1920 --samples 48 --name tiles-1920
python3 -B benchmarks/weave/architecture_report.py --combine build/weave/present-{812,204,548}
python3 -B benchmarks/weave/architecture_report.py --combine build/weave/tiles-{812,204,548}
python3 -B benchmarks/weave/live_report.py build/weave/live-{812,204,548}
for size in 1280 3840
do
  python3 "$lab" tileMotion --width "$size" --name "motion-$size"
  python3 "$lab" tileQuality --width "$size" --name "quality-$size"
  python3 -B benchmarks/weave/architecture_report.py "build/weave/motion-$size" "build/weave/quality-$size"
done
variants=stable,pair,solo,lanes
python3 "$lab" live --width 3840 --methods "$variants" --paired --metal --samples 80 --name quad-live
python3 "$lab" fine --width 1280 --methods "$variants" --name quad-fine
python3 "$lab" quality --width 3840 --methods "$variants" --name quad-quality
python3 -B benchmarks/weave/live_report.py build/weave/quad-{live,fine}
python3 -B benchmarks/weave/report.py build/weave/quad-quality
```
