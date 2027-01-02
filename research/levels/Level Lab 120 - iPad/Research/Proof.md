# Four scalar responses suffice, three cannot

**Error bounds · 1 January 2027 · Bounds for one 19 × 19 blur family.** The claim below is about how much information must be available for a later query at a single grid point. It does not impose a particular implementation or give a general lower bound on texture memory.

## 1. Precise claim

Let a single-channel patch x belong to the real cube [0,255]³⁶¹. For offsets i from −9 through 9, define

<div class="equation">pᵢ(t) = t<sup>i²</sup> / (4 ∑<sub>j ≡ i mod 4</sub> t<sup>j²</sup>) &nbsp; · &nbsp; v(t) = ∑ᵢ i² pᵢ(t) &nbsp; · &nbsp; K(v) = p(t) ⊗ p(t).</div>

All sums use exactly these 19 offsets. Each residue has mass 1/4. The derivative of v with respect to log t is the average of the conditional variances of i² and is positive for t &gt; 0. Thus t is unique for each requested variance in I = [2,165/16]. The included rational brackets verify both ends of this range.

A continuous encoder E sends the patch to m real numbers **before** a variance is requested. A decoder D, unrestricted as a function of the code and the variance, approximates the scalar dot product K(v)·x for every v in I. Its only image-dependent input is E(x). We measure worst absolute error in brightness codes over all patches and queries.

**Proposition.** The minimum m at error 2 is exactly **four**. In fact, four fixed filter responses achieve error below 1.9. Any continuous encoding into three numbers incurs worst error greater than 3.2. The upper construction preserves mass, the four-class marginal sums and the requested second moment on each axis. The final kernel is nonnegative even though some mixing coefficients are negative.

This is a different question from the adjacent two-read theorem. That theorem permits many stored responses but reads only a neighboring pair with rounded, variance-linear mixing. The four-coordinate decoder reads all four and uses a piecewise linear vector of signed weights. It also needs a small fixed table. Its result does not contradict the six-versus-seven count.

## 2. A finite construction

Sample K exactly at v = 2, 13/4, 11/2, 165/16. Store the four scalar responses at each location. Let B = 2²². At the 129 equally spaced query nodes vⱼ = 2 + 133j/2048, take the corresponding row aⱼ in [bank.csv](bank.csv) divided by B. Interpolate the four coefficients linearly in v between successive rows. This takes two table reads independent of the image. The FP32 table payload is 2,064 bytes. Every integer numerator is exactly representable and scaling by the power of two is exact.

The row sums are B. With q = (32,52,88,165), each row satisfies

<div class="equation">q · aⱼ = B (32 + 133j/128).</div>

Hence the two axial second moments of the blended kernel are exactly v in real arithmetic. The basis kernels are symmetric and each residue-pair has mass 1/16. Linear mixing with coefficient sum one preserves those constraints. Each endpoint mixture is verified entrywise nonnegative. Convex interpolation between the **combined kernels** then gives nonnegativity everywhere. No clipping is needed for the real filter. The maximum sum of absolute mixing coefficients is at most 1.800112. This also bounds amplification of a common per-field absolute error before coefficient arithmetic.

For unit-mass kernels A and K, the largest absolute response error on the patch cube is exactly (255/2)‖A−K‖₁. To see this, split the zero-sum residual into its positive and negative parts. Each has the same total mass. A binary patch supported on one part attains the bound.

The optimization used [linear programming](basic.py) with row sum, moment and positivity constraints, followed by [a small integer search](propose.py) for dyadic coefficients preserving the two equalities. The LP is a proposal mechanism. The proof uses only the fixed tables and elementary inequalities.

### Exact certificate

[verify.py](verify.py) folds symmetry into offsets 0 through 9 on each axis, retaining multiplicities. Within each residue it removes the smallest exponent before forming ratios. It bounds every numerator and denominator using endpoint powers of integer fractions, rounds each marginal outwards, and encloses products by multiplication of nonnegative bounds. The bisection in floating point only proposes brackets. Integer inequalities must verify them.

For each of 128 adjacent node pairs, enclose the relevant t range. Subdivide it, intersect the implied variance range with that row interval, and bound the affine mixture entrywise using the enclosed mixture endpoints. For signed coefficients the lower and upper stored bounds swap roles when multiplied by a negative number. Sum the larger absolute endpoint residual in each cell. Both boundaries are covered. The [successful log](verified.log) has 1,421 accepted closed subintervals with maximum enclosure below 1.900. This value bounds the maximum. It is not an estimate of its exact location.

### A second argument using conditional order

For t increasing, the conditional distribution of squared offset in each residue is stochastically increasing by the monotone likelihood ratio. Couple two such draws by a common quantile and pick the same sign for ties of equal squared magnitude. Whenever the two magnitudes differ, their squares differ by at least 8. The probability of a change is at most the conditional change in second moment divided by 8. Averaging residues and using the coupling bound gives ‖p(v)−p(w)‖₁ ≤ |v−w|/4. By the product rule for probability vectors,

<div class="equation">‖K(v)−K(w)‖₁ ≤ |v−w|/2.</div>

[Independent verification](independent.py) uses a uniform 8,192-interval mesh in v, exactly aligned with the coefficient table. At each point it evaluates integer powers at a nearby rational parameter. It bounds variance displacement by 2⁻³⁴ and accounts for flooring all 19 probabilities before forming the product. The resulting kernel L¹ allowance is below 2⁻³⁴. Coefficient sums in absolute value are below two, so three such allowances suffice for mixture and target. Because the mixture is affine on each subinterval of length h, its residual at any point is bounded by the largest endpoint residual plus at most h/4 in L¹. This follows by weighting the two distances by the opposite interpolation fractions. The [second bound](independent.log) is below 1.890 codes. The two programs share the proposed tables, with different validation arithmetic and reasoning. Both were developed in the same project. A third-party audit is still needed.

## 3. A lower certificate for arbitrary continuous encoders

Use four target variances 2, 3, 7 and 165/16. Let T be the matrix of those four exact kernel rows. For each sign vector s in {−1,1}⁴ there is a contrast zₛ in [−1,1]³⁶¹ satisfying

<div class="equation">sᵢ (T zₛ)ᵢ × 127.5 &gt; 3.2 &nbsp; for all i.</div>

The [eight stored witnesses](faces.csv) correspond to signs with first coordinate +1 and the other three signs in lexicographic order, negative first. Divide by 32,767, unfold absolute offsets in row-major order and define z₋ₛ = −zₛ. [rank.py](rank.py) proposes these contrasts by maximizing the smallest coordinate margin. The integer certificate establishes a lower margin above 3.2363. The alternative verifier checks the same inequalities separately.

For u on the boundary of [−1,1]⁴, interpolate the contrasts multilinearly with weights ∏ᵢ ((1+sᵢuᵢ)/2). The resulting z(u) is a continuous, odd, cube-valued map. Some coordinate uᵢ is ±1. Every vertex with positive weight has the same sign there, so 127.5 |(T z(u))ᵢ| &gt; 3.2.

Consider E(127.5 (1+z(u))). The boundary is an antipodally symmetric copy of the three-sphere by radial projection. By Borsuk–Ulam, any such continuous map into ℝ³ identifies two antipodal points. Their target responses at the indicated variance differ by more than 6.4 codes. A decoder with the same code and query must give the same answer, so its error exceeds 3.2 on at least one input. Any smaller dimension embeds into three. This proves the lower bound.

**A byte-input corollary.** Even an arbitrary encoder of integer-valued patches into three reals cannot reach two codes when the decoder is affine in those three values for each query. The four outputs must lie in one affine subspace of dimension at most three. Take a nonzero normal n and the vertex with signs matching n, choosing either sign at zero entries. Round its patch and its opposite to nearest byte values. Each output changes by at most 0.5 since its kernel is a probability vector. The normal projections of the two true outputs differ by more than 2(3.2−0.5)‖n‖₁. Their predictions have equal projection, so one has error greater than 2.7. This reasoning does not require continuity of the encoder.

## 4. Scope and prior work

A finite byte domain with unrestricted real encoding and arbitrary decoding can be indexed by one number. If a decoder can also inspect spatial neighbors, access the original patch or choose a code after learning the query, this lower bound does not apply. One stored channel is not one arbitrary-precision real on hardware. The certificates cover ideal samples and the scalar common-grid response. They do not prove a bound for FP32 instructions, spatial resampling, output packing, alpha treatment or perceptual quality.

The research candidate is the **matching finite upper and lower construction under this precise model**, including the nonnegative exact-moment mixture. Kernel expansion, signed weights, accelerated convolution and topological dimension bounds all have substantial precedents.

* [Perona, Deformable kernels for early vision](https://authors.library.caltech.edu/records/pvkj4-fmg64) studies finite basis approximations of deformable kernel families. [Steerable-scalable kernels](https://www.sciencedirect.com/science/article/abs/pii/026288569290011Q) treats continuum scale and orientation with discrete basis responses.
* [Accelerating Spatially Varying Gaussian Filters](https://graphics.stanford.edu/papers/spvarying/) considers spatially invariant filters and region-specific computation. Uniformly building all levels, as done here, is one design choice. Sparse evaluation is an important alternative.
* [Chimitt et al., Scattering and Gathering for Spatially Varying Blurs](https://arxiv.org/abs/2303.05687) discusses indexing mixtures at input versus output coordinates. This implementation gathers at the output.
* [DeVore, Howard and Micchelli, Optimal Nonlinear Approximation, §3](https://gwern.net/doc/cs/algorithm/1989-devore.pdf#page=5) develops lower bounds using continuous approximation widths and antipodal arguments. The proof above uses that classical principle with explicit witnesses for four blur queries.
* The project's [public predecessor](https://github.com/Rahiche/hyperblur/blob/main/RESULTS.md#711-fewer-levels-for-continuous-blur) and the 23 × 23 signed four-read control are direct antecedents. This construction targets 19 × 19, tests a stronger encoder model and enforces positivity of the mixed kernel and exact second moments.


