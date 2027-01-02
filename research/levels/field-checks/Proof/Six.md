# Independent check of the six disjoint forcing intervals

**Verdict.** All six proposed binary patches pass. At least six distinct exact samples of this 19×19 four-residue kernel family are necessary when a common bank must serve every patch and the prediction may never exceed the maximum sampled response to that patch. The claim holds for error at most 2.05 codes, hence also at 2. Any convex weighting qualifies, even content-dependent and nonlocal in scale, with no moment constraint and no limit on reads.

| Variance | White pixels | Gap to best exterior response, lower bound in codes |
|---:|---:|---:|
| 2 | 25 | 2.20634319 |
| 5/2 | 165 | 2.05277640 |
| 483/128 | 69 | 2.06222101 |
| 363/64 | 85 | 2.17238722 |
| 1069/128 | 108 | 2.12739582 |
| 165/16 | 292 | 2.19281793 |

The limiting gap is strictly between 2.05277640 and 2.05277641 at the second patch, left boundary 123293/2²⁰. These exact witnesses and cuts cannot establish a gap of 2.05278.

## Independent arithmetic

Run `python3 six.py tables/binary.csv` with assertions enabled. The checker reads only that CSV. [The log](six.log) identifies the file and lists both sides of each interval. Floating-point numbers are for display.

Every count fits the available 1, 2 or 4 offsets. The probabilities depend only on absolute offsets, so any assignment of these white pixels within each group works. Every variance lies within [2,165/16]. The five cuts match exactly between rows. The outer sentinel numbers are ignored.

Set y = t⁸ and remove the smallest exponent in each residue before normalizing. Use all four conditional denominator polynomials, including the repeated odd denominator. Their product times four is G of degree 32. Each pᵢ is Pᵢ/G. The moment is ∑i²Pᵢ/G, strictly increasing by the conditional variance identity. Exact dyadic bisection brackets each target y to 2⁻¹¹² and checks that the root lies inside the proposed open interval. With patch counts c, the response is R/D = 255∑cᵢⱼPᵢPⱼ/G². The numerator and denominator have nonnegative coefficients, so evaluating the numerator at the low bracket and denominator at the high bracket gives a lower bound.

For a left exterior [0,L/M], substitute y = Lz/(M+Mz). For a right exterior [H/M,∞), use y = (H+Mz)/M. Here M = 2²⁰ and z ≥ 0. Multiply both polynomials through by the substitution denominator to power 64. The resulting denominator has strictly positive coefficients. The response is a weighted average of the 65 numerator-to-denominator coefficient ratios with weights proportional to the denominator coefficients times zᵏ. The largest ratio on each of the ten exteriors equals the exact response at the finite cut. All shared boundaries, y = 0 by continuity, and the limit at infinity are covered without subdivision.

## Scope

A common bank of five samples misses at least one of six pairwise disjoint open ranges. On the corresponding patch every available scalar response falls short by more than 2.05277640. This also applies to one bank selected per image if the six patches can coexist unchanged in that image and the same bank must serve all six queries. The argument tolerates a total upward deviation of at most 0.05277640 above the maximum exact response at tolerance 2.

Do not extend the conclusion to per-patch bank selection, arbitrary kernels outside the family, or signed weighting. In particular, a nonnegative kernel produced by a signed mixture can still produce a value greater than every stored scalar. If both bank selection and the mixing rule can use the patch, two family samples at the patch's minimum and maximum response over the compact target interval can span every desired scalar. This proof establishes necessity only. Sufficiency at a given tolerance requires a separate construction.
