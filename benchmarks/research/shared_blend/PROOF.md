# A symmetry constraint on cached blur of a changing blend

## Model and normalization

Fix an even periodic grid, at least 36 cells along each axis, with 32×32 samples per cell. The size separates all the supports below. Equivalently test interior outputs with all needed inputs present, but use the torus for the encoder symmetry statements. Work in one channel. Two fixed opaque layers A and B have real values in [0,255]. Write C = 127.5, m = (A+B)/2 − C and d = (B−A)/2 at a pixel. The feasible set is exactly |m|+|d| ≤ C.

The time-varying control is a **single shared** sign-valued or real mask r at lattice vertices, with −1 ≤ r ≤ 1. The opacity is (1+r)/2, bilinearly interpolated inside each cell. Pixel centers have local coordinates (2i+1)/64. For a corner p ∈ {0,1}² write φₚ for the product of the two hat weights. Define

    M_c = mean_c m                     Q_cp = mean_c d φₚ
    f_c = C + M_c + Σ_p Q_cp r_(c+p)   target = G * f

G = g ⊗ g is a normalized, nonnegative, symmetric separable kernel. Its marginal decreases weakly from g₀ ≤ 1/2 to zero, with radius at most 11. Error is the supremum over layer pairs, masks and output grid sites, before any rounding or clipping. The encoder sees the layers before r. An arbitrary decoder gets only the summaries and mask. Measure **real coordinates per lattice site**. The construction also bounds convex interpolation of grid outputs by the maximum knot error. Lower bounds apply where the knots can be queried.

## 1. Strengthening the cell-local obstruction

As in [§7.24](../../../RESULTS.md#724-how-many-values-must-a-moving-blend-retain), take m = Ct and d = Cqⱼ on quadrant j, with |t|+‖q‖∞ = 1. This parameter sphere is antipodally homeomorphic to S⁴. Every continuous independent four-coordinate encoder has a collision at opposite parameters by [Borsuk–Ulam](https://mtaylor.web.unc.edu/wp-content/uploads/sites/16915/2021/11/borsuk.pdf). Choose one pair separately in every cell.

Use one global mask sampled from the constant, horizontal alternating, vertical alternating and checkerboard patterns, with probabilities 1/9, 2/9, 2/9 and 4/9, and a fair overall sign. The four restrictions to any cell are the four Walsh rows up to sign. Write q̂ = Wq/4 for the 4-point Walsh transform with entries Wₚₖ = (−1)^(p·k). The signed deviation in a cell divided by C is t ± λₖ q̂ₖ. The factors λ are 1, 1/2, 1/2 and 1/4 since each quadrant averages a one-dimensional hat at 1/4 or 3/4. Averaging the absolute value over signs gives the larger of the two magnitudes. Thus

    E |deviation| / C ≥ max(|t|, Σₖ |q̂ₖ|/9)
                       ≥ max(|t|, ‖q‖∞/9) ≥ 1/10.

Averaging over any convex filter gives one global mask reaching at least this weighted absolute deviation. Choose the brighter side of every collision for one scene and the darker side for the other. Their summaries coincide. The decoder incurs at least **12.75 codes** on one scene. This strengthens the earlier 7.5 lower bound. It does not establish the cell-local optimum.

## 2. Move the four shares to their common vertex

Gather Uᵥₚ = Q_(v−p),p. All four shares use exactly the same rᵥ. Transform zᵥ = W Uᵥ and name the four entries S, X, Y, H in binary order. Keep M, S, X, Y. Set H to zero, apply W/4 and scatter to reverse the gathering. This preserves every row and column sum of f for every mask. The lost response at output zero is

    Σᵥ Hᵥ rᵥ Dᵥ / 4,   Dᵥ = Σₚ (−1)^(p₁+p₂) G_(v−p)
                           = (gᵥ₁−g_(v₁−1))(gᵥ₂−g_(v₂−1)).

Each share has magnitude at most C/4. Since Σ |gᵢ−g_(i−1)| = 2g₀, the error is at most **C g₀²**. Set m = 0 and d = C(−1)^(c₁+c₂) constant throughout each cell. Then |H| = C and S = X = Y = 0. Taking rᵥ = sign(Hᵥ Dᵥ) attains the bound. A spatially uniform mask need not be exact for general inputs.

## 3. Matching lower bound with reflections

The comparison class stores three contrast fields, one real number per field per site, plus a separate midpoint-only cache (even giving away m for free is fine). The three fields can use the entire input. Shifts by one cell must simply shift the fields. Under the two axial reflections through a cell center, the output action must be linear, with commuting involutions on the checkerboard subspace. This includes sign changes, channel permutations and ordinary offset lattice fields. No symmetry is required of the decoder. The shared construction satisfies these assumptions. At a reflection a vertex maps to another vertex and its incident indices flip in that axis, giving precisely signed Walsh components.

Take m = 0. Modulate each of four within-cell patterns by the same cell checkerboard. The patterns are constant, sign across the horizontal midpoint, sign across the vertical midpoint and their product, at amplitude C. They have four distinct reflection characters about a cell center. Each input is unchanged by even-parity cell translations and negated by odd-parity translations. Consequently the **difference between encodings of the input and its negative** lies in the three-dimensional checkerboard subspace. Reflection equivariance and the sign exchange force that difference to have the input's character. Two commuting linear involutions have a simultaneous ±1 eigenbasis. At least one of four characters is absent. Its two opposite inputs therefore collide, even for a nonlinear encoder.

At a fixed output, maximizing over the independent vertex signs takes the sum of absolute response coefficients. Each constant factor of a pattern contributes Σ|gᵢ−g_(i−1)|/2 = g₀. A signed half contributes Σ(gᵢ+g_(i−1))/4 = 1/2. The two factors multiply. Thus every missing character costs at least C min(g₀,1/2)². This matches §2 exactly. This argument needs the stated symmetry action, with no continuity assumption on this subclass.

## 4. Remove reflection symmetry

Now require continuity and one-cell shift equivariance only, with the same three contrast fields and separate base. Modulate arbitrary quadrant values Cq by the checkerboard, ‖q‖∞ = 1. As before the difference of antipodal encodings is checkerboard, determined by just three numbers. It is an odd continuous map on S³ and has a zero. This collision works even if spatial support is global.

For a one-dimensional pair (a+b,a−b), its sup norm is |a|+|b|. The map L from these two half-values to the coefficients of all vertex signs, ignoring alternating signs and a possible orientation reversal, has entries

    (Lq)ᵢ = a (gᵢ−g_(i−1))/2 + b (gᵢ+g_(i−1))/4.

Pair i with 1−i. The sum of absolute values over the pair is the larger of |a| times the tap difference and |b| times half the tap sum. The exact minimum gain from ℓ∞ to ℓ₁ is

    ρ = min_{0≤u≤1} Σ_{j≥0} max(u(gⱼ−g_(j+1)), (1−u)(gⱼ+g_(j+1))/2).

Checking endpoints and the finitely many breakpoints suffices. The two-dimensional minimum is ρ². Apply L along columns, fixing a column that initially contained a largest entry. Its transformed ℓ₁ norm is at least ρ times that entry's magnitude. Apply L along each resulting row. The sum of row maxima before this second pass dominates that transformed column norm. Products of 1D minimizers attain this gain. Thus the collision costs at least **Cρ²**. The gain calculation is sharp for the test family. There is no assertion that some encoder realizes this lower bound.

## 5. Trade a quarter of the midpoint sites for mixed coefficients

Keep S, X and Y everywhere. At even-even sites keep H in the fourth slot, elsewhere keep an adjusted midpoint. Let P have two equal taps per distance 1, 3, 5 of respectively 24/40, −5/40, 1/40 per tap. Let F = (δ−P) ⊗ (δ−P). For every displaced M at cell c subtract M_c times F centered at c from the original M array. F₀ = 1 and every noncentral tap lands at a retained midpoint, so the modified array is zero at displaced sites. The decoder inserts zeros in these holes and in missing H slots. This is continuous and uses four scalars at every site. It commutes with two-cell translations. It changes the division of storage from 1+3 to 0.75+3.25. The test does **not** exclude joint coding of base and contrast in four one-cell equivariant fields.

For a chosen output phase, let e_c be (G * F)_c on displaced cells and zero elsewhere, and let hᵥ = |Dᵥ|/4 on vertices missing H and zero elsewhere. Translate coordinates so the output is at zero. The exact worst error is

    C Σ_c mean_c max( |e_c|, Σₚ φₚ h_(c+p) ).

For the upper bound apply the triangle inequality for the contrast and |m|+|d| ≤ C at every pixel. For equality take rᵥ = (−1)^(v₁+v₂) sign(Dᵥ). All incident terms at a pixel now have the same sign, its cell parity. If the first quantity dominates set m = C sign(e_c) and d = 0. Otherwise set m = 0 and d to C times cell parity. Both choices use black or white layer pixels. Using the sum of separate maxima instead would lose the strict separation at σ48.

[Integer evaluation](bounds.py) considers all four output phases. The quincunx control uses even-parity sites and a different F with all noncentral shifts odd-parity. Its certificate has the same form. The radius-five coefficients came from an exploratory ℓ₁ fit of shifted filters with unit mass, followed by rounding. The quarter rule used simple rational values near an analogous 1D fit, screened on the five development levels. The linear and cubic controls use P with per-side weights 1/2 and (9/16,−1/16). No optimality is claimed for these stencils.

## 6. The same regrouping gives a finite-rate objective

For any fixed quantization errors ΔM and ΔQ, the residual at an output is a scalar b = (G * ΔM) plus Σᵥ aᵥ rᵥ. Here aᵥ sums the four incident ΔQ values times the corresponding output weights. The mask supremum is |b|+Σ|aᵥ| and the largest residual jump between two masks is 2Σ|aᵥ|. [The transfer test](holdout.py) computes both and renders maximizing masks independently at the worst locations. This is a fixed-image bound in the linear model.

For iid fair mask signs, average the squared error over sites and signs. Distinct vertices have zero cross terms. In each vertex's four columns of translated G the Walsh combinations are products of (g ± shifted g)/2. The plus and minus terms are orthogonal since the two shifts have equal squared norms. With L and H₀ the squared norms of these half-sums and half-differences, the exact loss is

    mean (G * ΔM)² + [L², L H₀, L H₀, H₀²] · mean_v (W ΔUᵥ)².

The square on the vector is componentwise. Average the losses over the five kernels. This identity needs no high-rate or independent rounding approximation. It is an expectation over masks, with no claim that real masks are iid. The level weights follow from [codec.py](codec.py). The quadratic form also enables the neighboring rounding controls in [challenge.py](challenge.py). The mask supremum and this objective both change if a later render pass rounds its output.
