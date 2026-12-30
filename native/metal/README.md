# Reusing a wide blur during integer scrolling

[scroll.metal](scroll.metal) is a standalone Metal reduction stage. It consumes the current full-size RGBA8Unorm image and produces the same guarded RGBA16Float texture as a fresh average of each 32×32 block using integer sums. The packed filter and final draw are separate. The [test harness](../../benchmarks/scale/updates.mm) shows the encoder calls. The Flutter package does not dispatch these kernels.

Use only for known integer translation along one axis. A positive shift means that new pixel x reads old pixel x + shift wherever both are inside the source. Newly exposed content is unrestricted. For vertical scrolling, use y instead of x. UI layers that stay fixed should be composed separately. If text reflows, the viewport changes, a video moves independently, zoom or subpixel motion occurs, or the translation is unknown, rebuild. Never estimate a shift from a gesture and assume the pixels followed it.

## Bindings

Compile for Metal 3.2. Define `HB_SCROLL_VERTICAL` for vertical transport and omit it for horizontal. The grid has two replicated guard cells on every edge. Define X = ceil(width/32) + 4 and Y = ceil(height/32) + 4. Use at least one complete tile on the scrolling axis. The Metal SIMD group must contain 32 lanes. All indices below are slots on the same compute encoder.

* Texture 0 holds the current RGBA8Unorm source in display space. Supply premultiplied components. Disable automatic sRGB conversion.
* Texture 1 is a writable X by Y RGBA16Float grid in physical orientation.
* Buffer 1 holds two signed 32-bit parameters, residual in pixels and displacement in cells.
* Buffers 2 and 4 are distinct old and new arrays of X × Y `uint4` values. Swap after each submitted frame, respecting command dependencies. The arrays are transposed internally for vertical scrolling. Reset when the axis changes.
* Buffer 3 holds X × Y + max(X,Y) temporary `uint4` strip sums. The two persistent allocations and scratch together require 430,528 bytes at 3840×2160.

## Dispatch

1. On initialization or invalidation bind (0, 0) and dispatch `slideEdit` using X × Y threadgroups of 32 threads. Bind the current image at texture 2 as well. In this branch the old totals are ignored and the new totals initialize the next frame. If the entire source is unchanged, reuse the grid.
2. For a signed step of 1 to 31 pixels in magnitude, choose cell +1 above +16, −1 below −16 and zero otherwise. Set residual = step − 32 × cell. Dispatch `gatherEdit` with X × Y threadgroups of 32 threads. It needs only texture 0 and buffers 1 and 3.
3. Dispatch `applyEdit` with exactly X × Y threads, e.g. using `dispatchThreads` with a 16 × 8 group. Use the same parameters, source and scratch. This produces the next totals and grid. Ensure visibility between dispatches if using concurrent encoders or untracked resources. The matched two-image control uses `slideEdit` alone with the same parameters and the previous image at texture 2.
4. Filter and draw from the resulting grid. For jumps of at least 32 pixels this implementation can simply reset. The separate 32-pixel copy experiment assumes a complete horizontal tile grid.

The read bound in [Section 7.18](../../RESULTS.md#718-exact-transport-of-block-sums) counts fresh interior pixel queries with previous block sums as the only image statistics. It excludes partial blocks, the extra guard samples, writes, GPU cache-line traffic and all downstream blur work. There is no motion detector or error correction for incorrect metadata.
