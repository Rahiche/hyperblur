# HyperBlur Studio

Native macOS 14+ sample for Apple Silicon. Open the built app or run from this directory with Xcode and its Metal compiler installed.

```sh
bash build.sh --open
```

The two project photos and four synthetic scenes work offline. Optional 4K samples use the same public originals as the [Gaussian study](../../benchmarks/research/gaussian/published/gallery.txt). Pass STUDIO_PHOTOS pointing to a folder with kyoto.jpg and duck.jpg when building. The script checks the originals against the gallery manifest. The app center crops those to 3840×2160. The bundled comparison is a local demo. See the original [garden](https://commons.wikimedia.org/wiki/File:Kyoto_Yuhisai_Koudoukan_japanese_garden-c.JPG) and [duck](https://commons.wikimedia.org/wiki/File:Tufted_Duck_09_05_2025_02.jpg) for credits and licenses before redistribution.

## Try Smooth GPU

Studio starts in **Smooth GPU** at σ64 on a supported Mac. Drag the divider or start Auto sweep. **1:1** shows a centered crop at one image pixel per display pixel. Choose Fit to restore the full view.

* Choose **vs. Apple** and **Play pan** to compare Smooth on the right with Apple MPS on the left. Panning shifts the original photo by up to 32 whole pixels each way with repeated edge columns. Open photo works with the same controls. **Stripes** is a moving grating with a phase reversal, useful for spotting shimmer. **Light play** generates a fresh field of moving lights. Playback is capped at 30 Hz.
* Choose **vs. Gaussian** for the double-precision clamped reference. This freezes the displayed frame. **Difference** compares the selected mode with that reference, including when the preceding view showed Apple. Yellow indicates one RGB level and red indicates two or more. Maps with at most 512 differences enlarge sparse marks for legibility. Larger maps mark individual pixels. The count and peak always use unscaled RGB.
* The [Smooth encoder](../../native/metal/Smooth/README.md) works directly between two Metal textures. The Studio adapter also runs MPSImageGaussianBlur with clamp on the same frame at the same sigma using the same shared textures. Each bar measures the GPU time of that filter alone. The smaller totals include upload, encoding, waiting and readback for that filter. They exclude decoding, allocating CPU images, creating pipelines and MPS filters, the independent reference and display. **Run 5×** warms each GPU filter once, alternates execution order and shows independent medians for five runs. The initial GPU view uses this setting. Single-frame timings can vary substantially. The [GPU-resident benchmark](../../benchmarks/research/gaussian/gpu_motion4k/README.md) is a separate workload.
* If Metal setup fails the app selects Accurate and disables Smooth. Use `--cpu-only` to exercise this path. A failed GPU frame raises an error and the user can switch to a CPU mode. The Flutter package defaults are unchanged.

## CPU comparisons

Accurate uses the [guarded research prototype](../../benchmarks/research/gaussian/authors/README.md) (55) with a vDSP FFT work-limit fallback. Speed uses tier3. Classic uses the production default. All serve opaque sRGB bytes. The reference is a double-precision separable Accelerate FFT at ±5σ with clamped edges. CPU times measure a single full call including plan setup and release. Run 5× shows separate medians, without image decode, display or the difference map. The UI is for exploration. Timing here is affected by rendering, caching and foreground activity. It does not establish a speed comparison with other implementations.

Open photo reads locally, applies orientation and limits the long side to 3840 pixels. Transparency is flattened onto dark gray. Save writes the displayed HyperBlur result as PNG. The source assets remain unchanged. The compiler builds private scratch copies under build/studio. Pass STUDIO_BUILD to isolate build intermediates and STUDIO_APP to choose the bundle path. Run the app executable with --inspect and an existing scratch directory for a hidden automated tour and local snapshots of its own content. The tour checks CPU rounding, live and paused GPU scenes, the Apple comparison, the five-run timing path and restoration of CPU mode.

### See an actual rounding failure

Click **Rounding**. This selects σ64 and Difference. Choose **Earlier** to see the previous lsStrip path miss 18 red bytes by one level. Several yellow markers overlap. Return to **Accurate** to see the repaired result. Before & after shows the structured input. The fixture is the exact 1168 × 1168 σ64 coarse witness from the [adversarial study](../../benchmarks/research/gaussian/published/results/witness.csv), saved losslessly. Earlier occupies the Classic slot only on this scene. Exact agreement for this test does not guarantee correct rounding on every input.
