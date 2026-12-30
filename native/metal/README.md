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

## Two-dimensional motion and damage

[transport.metal](transport.metal) handles signed integer shifts in both dimensions. See the [driver](../../benchmarks/scale/transport.mm) and [derivation](../../RESULTS.md#720-motion-in-two-dimensions-with-independent-changes). Use the same RGBA8Unorm input and guarded RGBA16Float output as above. All arrays now use physical row-major indexing, including the guards. Set X = ceil(width/32) + 4, Y = ceil(height/32) + 4.

* Buffer 1 holds two int2 vectors and two uints. The vectors hold shift and nearest whole-cell offset. Use new(p) = old(p + shift) outside changes. Round each shift/32 to the nearest integer, with either sign at a tie. Use a direct reset for jumps larger than the image. The harness covers magnitudes through 30. The uints hold limit and reset. Use limit 0 for exact state or up to 8 for bounded error. Reinitialize before switching strategies.
* Buffers 2 and 4 each hold X × Y cells of 32 bytes. Each holds four unsigned 32-bit sums, an unsigned damage count and 12 bytes of padding. Buffer 3 holds X × Y entries of four uint4 sums each, 64 bytes per cell. At 4K the two states and scratch together take 1,142,784 bytes.
* Buffer 5 holds X × Y uint2 records. Supply a conservative count of changed pixels in each **previous** tile after mapping. Include both newly covered and uncovered content. Mark uncertain cells with 1024. Counts cover all changed mapped pixels, including changes outside the principal fragment. The second word is used only for the two-image control. If the count is one, set it to the old local pixel index y × 32 + x. For an unknown location, supply 1024 for this control. Unused guard entries can be zero.

Start with reset 1, shift and cell zero. Bind distinct history buffers even on reset. Dispatch hbSplit with X × Y threadgroups of 32 threads, followed by hbJoin with exactly X × Y threads. Ensure the second pass sees all first-pass writes. Swap history only after successful submission with correct synchronization. Use reset 0 for subsequent calls. The old image is unnecessary for this pair. The comparison kernel hbPair instead takes the previous full-size image at texture 2 and uses a single dispatch of X × Y threadgroups of 32. On reset bind the current image there too. Reinitialize after a lost update or unknown change. The app must supply reliable movement and edit metadata.

## A sequence of single-axis pans

Compile [pan.metal](pan.metal) after transport.metal. The [driver](../../benchmarks/scale/pan.mm) includes both via [pan.metal](../../benchmarks/scale/pan.metal). Supply the same input and output textures. Buffer 1 holds three consecutive signed 32-bit integers for cumulative shift **from the last reset**, vertical flag and mode. Mode 0 caches exact columns or rows, 1 selects nearest alignment, 2 interpolates and 3 transfers conditional midpoint estimates. Dispatch hbPan with X × Y threadgroups of 32 lanes. Buffer 2 is private history, containing floor(width/32) × floor(height/32) × 32 ushort4 elements for mode 0, or half that many for the other modes.

Start with shift zero. That pass initializes every complete tile and emits the current grid. Follow with integer offsets in one direction. Reset with shift zero on a turn, independent edit, new axis or mode, unknown correspondence, resize or loss of history. Reset when the source no longer overlaps. Our trials reset every eighth frame. In-range unobserved pixels must match the anchor exactly. The native path can store exact sums. The Flutter path uses quantized intermediate images, a different history layout and different update rules.
