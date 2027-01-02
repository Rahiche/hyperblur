# What changes when four fields can mix freely?

**The previous separation depends on splitting midpoint and contrast.** A single translation-equivariant convolutional encoder with four real fields and a mask-dependent decoder guarantees **≤ 5.20495 codes** at σ48. It preserves both axial reflections. This beats the 6.45480 lower bound for three contrast fields plus a separate midpoint and the 6.37155 attained error of the period-two quarter layout. No alternating storage is needed. The result concerns a cached bilinear blend followed by the same saved filter on both sides. It does not establish Gaussian approximation quality or a speedup.

**Independent cells admit two sharp results.** The 12.75-code lower bound increases to **17.59028** with a matching two-cell convex average. If the encoder must be identical in every cell, the minimax error is **21.84126** for each convex average, including each specified Gaussian. In both cases a linear encoder and mask-dependent linear prediction suffice. These claims allow real-valued inputs and four continuous real coordinates per cell. [Proof and exact constants](LOCAL.md) · [Verifier](local.py) · [Feasible pixels](witnesses.json)

## What the experiment changed

The original representation gathers four contrast integrals at each shared mask vertex, then drops their mixed Walsh difference H. We store the three other differences or sums and add a high-pass filtered H to the midpoint. The fourth field can thus carry rapidly alternating contrast while still carrying the static average. The decoder estimates missing contrast in groups of four vertices and corrects the result after mask multiplication. [Construction and proof](MIXED.md) · [Encoder and decoder](mixed.py) · [Rational check](mixbound.py)

| σ | Free four-field lower | Third-difference upper | Attack on third | Split lower | Quarter exact | Quincunx exact |
|---:|---:|---:|---:|---:|---:|---:|
| 48 | 1.8296 | 5.2049 | 4.0019 | 6.4548 | 6.3715 | 7.7041 |
| 57.82 | 1.4434 | 3.6994 | 2.9249 | 4.8707 | 4.6274 | 3.2738 |
| 70.44 | 1.0212 | 2.5451 | 2.0080 | 3.5442 | 3.2207 | 2.1573 |
| 85.39 | 0.6986 | 1.7036 | 1.3474 | 2.5279 | 2.1696 | 1.4497 |
| 104 | 0.4694 | 1.1287 | 0.8841 | 1.7541 | 1.4415 | 0.9708 |

Entries are rounded to nearest. All rows use the phase-balanced five-level bank, before clipping or rounding. Both fixed stencils beat the split lower bound and quarter rule at all **21** evaluated knots including the related four- and seven-level banks and one-class Gaussian fit. The quincunx control has a smaller exact error than our cap at four of the five listed widths and at σ48 of the one-class fit. That comparison stays unresolved when the attack falls below quincunx. [All bounds and exact fractions](certificate.csv) · [Original controls](../results/bounds.csv)

* **Failed approach.** An exploratory LP tried to recover one H at a time with local linear combinations of the four fields. On a 6×6 neighborhood with 4×4 pixels per cell, the best coarse residual-plus-leakage score across 21 choices was 0.97403 times the uncorrected scale. Beating the quarter rule required below 0.834. This was a screening proxy. It gives no lower bound on other designs. Grouping let several signed terms cancel before taking absolute values. A numerical search at σ48 gave the main stencil after hand rounding. The third-difference alternative used a conventional finite difference. Replacing the coarse leakage estimate by exact pixel cancellation made the latter's guarantee slightly better. [Search](design.py) · [Log](design.txt). A final relaxed search changes the encoder per width and assumes complete coverage. It is excluded from the fixed-encoder claims.
* **Falsification.** At σ48 the checker mask with gradient signs reached 3.79109 on third. Alternating exact sign choices for the mask and maximizing pixels raised that to 4.00194. Main reached 4.21535 against a cap of 5.21833. Neither is proved globally worst. The tests used 17 starts, up to nine source maximizations each, a 36×36 torus, and independent interpolation and averaging of the winning binary 1152×1152 layer pairs. [Attack code](attack.py) verifies the mask and pixel adjoints, an independent residual expansion, checkerboard collisions, zero-mask leakage, translations and both reflections on all kernels. [Raster results](attack.csv)

## What fails in practice

[Transfer test](transfer.py) reuses the [two Flutter pairs](../METHODS.md#fixed-rate-controls), city to peaks and city to tide. Sources were familiar and share one layer. Only the mask changes. Each of 32 wipes uses a 120×68 mask cropped to the 66 full rows. Exclude 17 cells on each edge to score a common 86×32 interior across all methods. Pool both pairs, RGB, all sites, poses and five widths equally. Temporal RMS uses 31 consecutive differences of the errors. Peak is a maximum over these samples. [330 rows](transfer.csv) · [Pooled numbers](replay.txt)

| Method | RMS | Peak | Temporal RMS |
|---|---:|---:|---:|
| Drop cell Walsh mixed term | 0.00138 | 0.02945 | 0.00194 |
| Identical local minimax predictor | 3.69423 | 9.68454 | 3.58151 |
| Shared vertex, drop H | 0.00929 | 0.10922 | 0.00941 |
| Quarter | 0.01244 | 0.18211 | 0.01092 |
| Quincunx | 0.02679 | 0.43493 | 0.01394 |
| Main without correction | 0.00942 | 0.12140 | 0.00941 |
| Main | 0.00900 | 0.14513 | 0.01001 |
| Third | 0.00915 | 0.14738 | 0.01025 |
| Main, 4×8 bits | 0.15013 | 0.80703 | 0.03837 |
| Third, 4×8 bits | 0.12494 | 0.77014 | 0.03844 |
| Cell Walsh, 32 bits joint rounding | 0.02468 | 0.18958 | 0.02045 |

The four-byte controls use signed uniform grids with a zero code and conservative full range C(1+α) for the mixed channel. The five-coefficient baseline uses the existing optimized 32-bit codebook. There is room for better quantization. The prototype adds four separable corrections to the base blur, plus neighborhood operations, so the count of real fields alone is a poor guide to runtime or storage in bytes. No new native timings or device claims. The cell minimax predictor is particularly bad on wipes. It sacrifices smooth-mask accuracy to control the worst independent corner signs.

## Scope, related work and next test

[DeVore, Howard and Micchelli](https://research.ibm.com/publications/optimal-nonlinear-approximation) and [Cohen et al.](https://arxiv.org/abs/2009.09907) study nonlinear widths and stability. [Krieg, Novak and Ullrich](https://arxiv.org/abs/2406.07108) relate widths and recovery bounds. [Ettehad and Foucart](https://arxiv.org/abs/2004.00192) treat optimal linear-functional recovery. The use of antipodal collisions and convex duality has substantial precedent. [Alleysson et al.](https://ivrlwww.epfl.ch/supplementary_material/AlleyssonSH05/index.html) exploit spatial-frequency separation in color sampling. Mixing signals by frequency is established. [Sloan et al.](https://www.microsoft.com/en-us/research/publication/precomputed-radiance-transfer-real-time-rendering-dynamic-low-frequency-lighting-environments/) and [Ng et al.](https://graphics.stanford.edu/papers/allfreqmat/) precompute transfer for varying controls. See also the [earlier comparison tests](../README.md#comparison-with-existing-techniques). I found no matching sharp independent-cell constants or four-field separation for this shared bilinear mask problem in the sources checked.

The storage comparison measures **how independent local storage, cross-cell sharing and the split of the stored quantities affect minimax error**. At σ48 the free shift-equivariant minimax interval is still about [1.83, 5.21]. The attack value 4.00 concerns only one construction. The next test is to bound the class of linear convolutional encoders from below using the null direction of their four-by-five frequency response at intermediate frequencies. Optimize over the phase of real sinusoidal inputs and the independent vertex signs. Check physical feasibility in the full pixel body. That argument would cover linear encoders only. A separate engineering study would need a real finite-rate or runtime win before changing HyperBlur.

## Replay

From this directory with Python 3.14.3 and assertions enabled, the first command uses only the standard library. The other two use [the existing requirements](../requirements.txt). The replay regenerates the four result tables in memory and compares with the saved data. Exact checks require identical text on the recorded platform. Numerical comparisons use 1e−9 absolute or 1e−8 relative tolerance. The optional LP generator can return other feasible witnesses across solver versions. The rational proof uses the saved file directly.

~~~sh
python3 -B replay.py --exact
python3 -B replay.py
python3 -B design.py
~~~
