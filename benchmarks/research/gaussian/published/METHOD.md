# What a strip query computes

[Implementation](strip.h) · [Escalation rules](decide.h) · [Private build patch](refine.patch) · [Integer interval calculation](bound.py) · [Exported masks](results/coefficients.csv.gz)

## Reuse the integer image before floating point reduction

Take each RGBA8 channel separately, with replicated edges. For the stride-four grid use the 19 coefficients of (1 + z + z² + z³)⁶ / 4096 on each axis. Keep the numerator of the 2D result after subtracting 128 × 2²⁴. Its range [−128,127] × 2²⁴ fits signed int32. The prototype keeps those bits in the original four-byte slots and converts to float at the first cascade load. The extra precision costs no additional dense array. The outermost grid samples are already fully on the replicated side, so a translated grid coefficient beyond the guard can fold onto that sample.

The [previous analysis](../METHODS.md) and [paired synthesis](../challenge/pairs.h) generate the fast initial prediction. The pyramid goes through stride eight to stride sixteen for σ ≥ 64, otherwise to eight. Fit the phase weights by least squares against the actual discrete response. The finite-target fits have six more shifts on either side than the [previous prototype](../challenge/README.md). Output knots are σ/4 apart, with eight-tap interpolation. At σ64, mirrored phases share arithmetic. The FP32 biased add in the previous prototype gives both a provisional byte and a cheap test for proximity to rounding boundaries.

## Localize the hard cutoff

Let g be the **normalized** discrete Gaussian on [−5σ,5σ] and zero elsewhere. On the stride-four lattice, fit the *smooth* Gaussian, including tails, to translates of the 19-tap analysis stencil. Use a banded Cholesky solve with shift indices through ±(8σ/4 + 1). Divide by the normalized stencil scale as in the code and use the Gaussian mass inside ±5σ for normalization. Only then discard shifts whose centers are outside the target support. This order avoids fitting a step throughout the interior.

For a given output phase let A denote the clipped coefficients composed with the analysis stencil. Compute b = g − A **only within nine samples of either cutoff**, zero elsewhere. These bands travel with the requested point. They are unrelated to image borders. The final estimate uses

    Aₓ ⊗ Aᵧ  +  bₓ ⊗ gᵧ  +  gₓ ⊗ bᵧ

on centered source values. Add back 128 once. The first term is a separable FP64 point query on the exact retained grid. The two residual terms use four narrow source strips with NEON FP32 inner products and FP64 accumulation. At σ64 a full source dot covers 641² positions. The decomposition uses 161² reduced positions and at most 4 × 19 × 641 source terms, before folding edges or skipping zero rows. Those counts describe the geometry. The measured speedup includes cache effects, vectorization, branches and planning.

## Bound on this final computation only

Write eᵢ = gᵢ − Aᵢ and rᵢ = eᵢ − bᵢ for each axis. Expanding the product gives the exact difference between the desired kernel and the estimate as

    rₓ ⊗ gᵧ  +  gₓ ⊗ rᵧ  −  eₓ ⊗ eᵧ .

Consequently any centered byte image has absolute error at most 128 (2r + e²), where r and e are the largest 1D L1 norms over all four phases. Clamping and folding can only decrease these norm bounds. Evaluating g in the residual terms allows a second-order product error without a separate corner correction.

[coefficients.cpp](coefficients.cpp) exports binary64 mask, strip and target values as hexadecimal literals. [bound.py](bound.py) places those exact values and the integer stencil composition on a 144-bit fractional grid. For each true exponential, alternate degree 28 and 29 Taylor sums on [−25/32,0] for exp(−j²/(32σ²)), then square the positive interval outward four times. Divide by outward bounds on total mass. The code checks the trigger comparison using integer and rational arithmetic before writing decimal summaries.

The estimate below includes a conservative arithmetic allowance. Assume the measured masks, exact integer reduction, round-to-nearest IEEE arithmetic without overflow or fast-math reassociation, and the indicated reduction trees. Let h = max ‖b‖₁, m = maximum absolute sum of the grid mask, t = ‖stored g − g‖₁ and γ(n,p) = n / (2ᵖ − n). Bound each mixed-precision path by 96 FP32 operations, allowing input coefficient conversion, up to 60 dependent 16-pixel block FMAs at the widest setting, and horizontal reduction. Each FP64 path has fewer than 4096 operations, allowing folded masks, both axes of the at-most 241-wide grid, the at-most 961-wide source, folded tails, scaling and addition. Absolute sums bound cancellation. The extra terms are

    H = (1 + t)(1 + γ(96,24))
    256 h (H − 1) + [128 (m² + 2 h H) + 128] γ(4096,53) + 10⁻²³.

The last slack covers tiny subnormal roundoff. The arithmetic analysis assumes the implementation follows those paths. It is not a machine-checked proof of the compiled program.

| σ | L1 before | L1 after | Total code error upper bound, rounded up | Direct dot trigger |
|---:|---:|---:|---:|---:|
| 32 | 1.986e−7 | 2.066e−9 | 5.291e−7 | 6e−7 |
| 48 | 1.368e−7 | 1.675e−10 | 4.319e−8 | 6e−8 |
| 64 | 1.043e−7 | 2.871e−11 | 7.618e−9 | 1e−8 |
| 80 | 8.419e−8 | 7.367e−12 | 2.127e−9 | 1e−8 |
| 96 | 7.057e−8 | 2.435e−12 | 8.437e−10 | 1e−8 |

[Exact calculation inputs and output](results/bound.csv). The largest discrepancy from the independent FP64 reference in 10,311 traced σ64 development queries was 1.34e−11 code **before** any direct source dot. [Trace](results/diagnostic.csv.gz)

## Which values reach the computation

All thresholds are distances to a half-integer in byte codes. At σ64 the standard policy checks 5/65536 after the dense FP32 result, 12e−6 after the stride-sixteen point evaluation and 5e−6 after the stride-eight evaluation. Each recheck bypasses the knot interpolation. The first two point evaluations accumulate in FP64 from grids stored in FP32. At smaller σ the first point evaluation uses stride eight and its 12e−6 test leads directly to the last stage. The wide variant uses 7/65536, 20e−6, 9e−6. The quick variant uses 3/65536, 6e−6, 1.5e−6.

- **strip** goes straight to the final strip query at the last stage. **dot** goes straight to the conventional NEON FP64 source dot.
- **lsStrip** first screens with a direct least-squares fit to the finite target on the retained stride-four grid. If within 1.5e−6, use the strip query. **lsDot** uses that same screen followed by the full source dot. **plain4** stops after this least-squares fit.
- **fallback** runs lsStrip, then rerenders using vDSP FP64 if any stage reaches its budget. In sequence the budgets are floor(WH/512) + 120, floor(WH/2048) + 120 and floor(WH/8192) + 30. Raw modes skip additional refinements when capped.

The earlier cutoffs, including the optional least-squares screen, are empirical. The final bound says nothing about a point that never reached that stage. The final source dot also uses finite precision. [Counterexamples](results/witness.csv) exhibit actual incorrect decisions at unsaturated workloads.
