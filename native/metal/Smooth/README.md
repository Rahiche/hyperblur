# HyperBlur Smooth

A reusable Swift and Metal encoder for a wide, Gaussian-like blur on moving opaque SDR images. The native library has no dependency on Studio, Apple MPS or the research harness. The [Studio adapter](../../../apps/blur_studio/GPU.swift) shows the integration. The [4K study](../../../benchmarks/research/gaussian/gpu_motion4k/README.md) includes speed controls and tests for shimmer.

## Integration

Build `Smooth.metal` into the Metal library and include `HyperBlurSmooth.swift` in the host target. Studio compiles the shader with Metal 3.1 and bundles a separate metallib. Create one instance for each serial submission stream and reuse it. The caller owns the textures and command buffer.

```swift
let filter = try HyperBlurSmooth(queue: queue, library: library)

// Each frame, after the producer and before the consumer
try filter.encode(source: input, destination: output, sigma: 64, into: commandBuffer)
commandBuffer.commit()
```

* Use a supported Apple GPU with 32-lane SIMD and Apple GPU family 7 or later. Tested on an Apple M3 running macOS. Choose another path if pipeline initialization fails.
* Use distinct, non-overlapping 2D textures of the same size and format, either RGBA8Unorm or BGRA8Unorm. The input must be shader-readable and the output renderable. Use display-encoded opaque bytes. There is no color conversion, alpha handling or tone mapping. Other input types need separate validation.
* Use a retaining command buffer on the same queue with no open encoder. Keep submissions in order, use normal resource hazard tracking and synchronize any cross-queue dependencies externally. Never call the same instance concurrently. Discard a partially encoded command buffer on failure. Check completion for GPU errors.
* The five supported values of σ are 32, 48, 64, 80 and 96 source pixels. Unsupported strengths throw. Animate the input at a fixed strength. Changing between 32 and 48 switches grids, so this interface does not promise a continuous radius animation.
* Four private half-float grids are reused until the dimensions or grid pitch change. They contain no history. The first pass covers the image and one ring of clamped tiles. It projects each tile onto four corners. The next passes join adjacent contributions, apply two separable Gaussian filters and expand to full size with a filtered draw. The 16-pixel grid at σ32 uses three samples per 2×2 cell. Larger strengths use alternating pairs on a 32-pixel grid.
* Output is approximate. Small changes in encoded RGB near rounding thresholds are expected. The measurements describe the tested inputs and hardware only.

## Verification

From the repository root with Xcode and its Metal compiler installed, run

```sh
MTL_DEBUG_LAYER=1 bash native/metal/Smooth/test.sh
```

The test checks validation errors, resource reuse, changes of shape and strength, odd sizes, both channel layouts, constant colors, opaque alpha, clamped steps and a moving grating. The grating reverses phase at its center. At each strength the test follows 513 interior pixels over 33 positions, comparing them to a direct double-precision Gaussian. The regression limit is two levels for peak error and change in error. On the local M3 both measured one level at every strength.

For comparison with another implementation, the following accepts one raw opaque RGBA8 frame and writes one raw frame. Running this on the 4K library photo gave byte-identical output to the study at each of the five strengths, using `splat16Three_rt` at 32 and `splatTwo_rt` otherwise.

```sh
bash native/metal/Smooth/test.sh 3840 2160 64 < input.rgba > result.rgba
```
