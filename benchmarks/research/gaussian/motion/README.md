# Motion lab · one viewer, ten side-by-side comparisons

**The finer HyperBlur grid and libass each tied the Gaussian for this viewer on all three shared scenes.** HyperBlur Default tied on Night market and Changing blur. The viewer preferred Gaussian on Fine lines and slightly on Library, where both were acceptable. No general perceptual equivalence follows from this session.

[Votes in order](results/viewer.csv) · [Metrics and timings](results/summary.txt) · [Viewer](index.html) · [Renders](gallery.py)

| One M3 thread, full RGBA8 calls | 1080p σ32 median ms A / B | 4K σ64 median ms A / B |
|---|---:|---:|
| Default | 1.22 / 1.21 | 2.82 / 2.84 |
| Fixed 4-pixel analysis and 8-pixel synthesis | 2.37 / 2.41 | 15.03 / 15.55 |
| libass 0.17.4 NEON with native exterior | 5.45 / 5.40 | 22.71 / 23.22 |
| Studio Speed | 5.82 / 5.68 | 16.77 / 17.20 |

The finer setting reuses the existing area algorithm with [different spacing](extra.cpp). [Timing](motion_time.py) rotates six methods across moving crops of four native photographs, two warmups then twelve timed frames per method and photo. Medians pool 48 calls per launch. Setup, render and teardown included, decode, crop, SHA and presentation excluded. Output hashes repeat across both launches. Paired per-photo median speed ratios of the finer grid vs native libass were 2.30× / 2.22× at 1080p and 1.53× / 1.53× at 4K. 4K p95 was 17.44 / 16.77 ms for the finer grid. The two implementations do different work at image borders. Native libass filters three mask planes, uses its own dither and transparent exterior. Its replicated 384-pixel halo control is also in the timings. The shared interior step widths match closely across 32 offsets in [step_full](results/step_full.csv). Discard the short-height width.csv pilot for native libass as its exterior contaminated the plateau.

## What was seen

The viewer randomly assigned sides on every load and exposed method names after decisions. The scene order was conversational and the same person saw repeated clips. There were no forced-choice or catch trials. These are informal observations. The 896 × 480 lossless frames played at a shared target of 60 fps in a browser, with 96 frames played forward and backward. Pans shift one pixel at a time at σ32, cropped from a larger blur with 192 pixels of guard. The rigid translation allows one padded FP64 reference and translated crops. A separate stationary scene varies σ from 24 to 71.5 in half steps against a SciPy FP64 Gaussian at radius ceil(5σ). The sweep uses the padded libass path. Only appearance was judged. Playback did not measure render latency. This trial did not evaluate full-screen 4K or compare the two methods directly.

[Frame scores](results/loops.csv) compare changes in luminance error after tracking the same scene point and averaging signed changes over 8 × 8 neighborhoods. This is a diagnostic, with no asserted visibility threshold. Library peak fell from 0.532 to 0.263 code, Fine lines from 1.956 to 1.234, and the sweep from 0.614 to 0.284 with the finer grid. [VMAF](https://github.com/Netflix/vmaf) and [SSIM](https://ece.uwaterloo.ca/~z70wang/research/ssim/) are secondary checks through FFmpeg libvmaf after YUV420 conversion. Even Default on Fine lines scored 0.9994 SSIM despite a clear viewer preference. A deliberately aliased point sampler is a negative control. Its high-contrast stripe sequence is excluded from the player.

## Reproduce

Use the [parent preparation](../shared_pass/PROTOCOL.md) and the two sets of [gallery](../shared_pass/gallery.py) and [extra](../shared_pass/extra.py) photos in the shared-pass scratch tree. With FFmpeg 7.1.1 including libvmaf, run `bash replay.sh AUTHORS PUBLISHED SHARED NEW` using absolute scratch paths. Open NEW/player/index.html. The replay carries the original ratings rather than simulating a person. The archived analysis, timing and UI tests were run in stages. Recompute the tables here with `python3 report.py`. This directory is isolated from the shipping code.

The next useful speed target is a middle spacing or local refinement that preserves Fine lines and Library motion stability at the cost of Default. Check native-resolution playback and a wider set of viewers before claiming visual equivalence.
