# What the JPEG experiment adds

## Established techniques

[Sharp's pipeline](https://github.com/lovell/sharp/blob/main/src/pipeline.cc#L207-L253) conditionally shrinks JPEGs on load and [can apply blur later](https://github.com/lovell/sharp/blob/main/src/pipeline.cc#L689-L695). Those lines alone do not show a return to the original resolution. [Meta's 2015 preview system](https://engineering.fb.com/2015/08/06/android/the-technology-behind-preview-photos/) chose a tiny JPEG preview size based on the desired Gaussian blur strength.

[ImageJ](https://wsr.imagej.net/ij/developer/source2/ij/plugin/filter/GaussianBlur.java.html) accounts for downsampling and upsampling in its CPU Gaussian blur. [Blender's CPU implementation](https://github.com/blender/blender/blob/main/source/blender/compositor/algorithms/intern/downsampled_gaussian_blur.cc#L292-L323) compensates for box reduction and cubic reconstruction. Evaluating its formula at stride 32 and σ64 gives the same target residual variance as HyperBlur, approximately 3.583415 grid pixels squared. The two implementations choose scales differently.

[Berjón et al., Appendix B](https://arxiv.org/pdf/1510.02975) analyze curvature-based adjustments to linear segment endpoints under continuous squared error. HyperBlur's correction preserves the discrete mean at 16 pixel centers. Equal weighting across filter phases has precedent in [multirate interpolation, section II](https://www.cambridge.org/core/journals/apsipa-transactions-on-signal-and-information-processing/article/checkerboard-artifacts-free-convolutional-neural-networks/9F3A72B4581D101881B4A08C09150914).

## What this benchmark establishes

The JPEG path averages every decoded cell in each block. HyperBlur's separate sparse sampler plays no role. In the [M3 ablation](../../jpeg/experiment/ablation/summary.csv), both horizontal ramp methods drew the 4K frame in about 1.33 ms versus 5.56 ms for direct cubic. The correction reduced mean absolute disagreement with cubic by 38% before JPEG encoding, with only a 0.03 dB post-encoding gain over plain ramps. A same-variance ordinary Gaussian matched the phase-balanced filter's speed and scored slightly higher on these two photos. None of the external implementations above were timed in this ablation.

**Interpretation.** The evidence supports a useful implementation combining dense scaled JPEG decoding, a phase-balanced residual and corrected 16-pixel horizontal ramps. The reviewed sources did not identify this precise combination elsewhere. The controls attribute most of the reconstruction speedup to using ramps, and the correction's contribution to closer agreement with cubic.
