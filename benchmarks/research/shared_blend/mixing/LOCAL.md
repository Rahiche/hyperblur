# Four independent numbers per cell

Use the [shared mask model](../PROOF.md) on an even torus. Here the filter may be **any convex average of cells**. The output may be a single average or a collection of averages measured in the maximum norm. The two layers are arbitrary real scalar fields in [0,255]. The encoder in a cell sees only its own pixels before the shared mask arrives. It is continuous with four real outputs. The decoder may use all summaries and the mask, with no regularity assumption.

| Allowed encoders | Quadrant-constant pixels | Arbitrary 32×32 pixels | What is sharp |
|---|---:|---:|---|
| May vary by cell | 85/6 | 2533/144 ≈ 17.59028 | Largest lower bound valid for every convex average |
| Identical rule in every cell | 85/6 | 377417/17280 ≈ 21.84126 | Minimax error for **each** convex average, even a whole collection |

The first line has an attaining two-cell average. Its value for a specified Gaussian with location-dependent codes remains open. The second line includes a fixed Gaussian. Both lines concern independent cells. The shared convolutional construction reads neighboring cells and lies outside both classes.

## Reduction to a direction in each cell

Divide all centered values by C = 127.5. For each pixel write m = (A+B)/(2C) − 1 and d = (B−A)/(2C). Feasibility is |m|+|d| ≤ 1. Let K be the body of y = (t,q) = (mean m, mean d φ) with the four bilinear hats φ in 00,01,10,11 order, at pixel centers. The response apart from the bias is t+r·q, with r the four shared corner signs or values in [−1,1]. The support function of K is

    h_K(z) = mean_pixel max(|z₀|, |Σₚ zₚ φₚ|).

K is a centrally symmetric full-dimensional polytope. Already the four quadrants give independent q directions since the two-by-two half-interval hat matrix is invertible. For quadrant-constant inputs the same formulas on the 2×2 midpoint grid are exact by bilinearity.

There is a continuous odd lift of ∂K to feasible pixels. In the barycentric subdivision of its boundary choose feasible lifts of each face barycenter in antipodal pairs, then interpolate on each simplex. Convexity ensures feasibility and linearity ensures the right moments. Radial parametrization identifies this boundary antipodally with the four-sphere. [Borsuk–Ulam](https://mtaylor.web.unc.edu/wp-content/uploads/sites/16915/2021/11/borsuk.pdf) applied after the lift gives a collision at ±y on the boundary for each encoder rule. Use the same pair wherever a rule repeats.

For any given mask and output, choose the orientation of each collision independently to make every weighted cell contribution nonnegative, and then flip the entire input. The encoded arrays agree and half the output difference, in normalized units, is

    Σ_c w_c |t_c + Σₚ r_(c+p) q_cp|.                                      (1)

There is also a converse. For a chosen boundary direction y, take a supporting linear functional ℓ with ℓ(y)=1 and |ℓ|≤1 on K. Project x to x−ℓ(x)y and store it in four coordinates on ker ℓ. Decode by direct substitution. Each residual is a multiple of y with magnitude at most one, so (1) bounds the error. As a result, **minimizing the maximum of (1) over boundary directions gives the exact minimax problem** for any fixed collection of averages and any prescribed partition of cells into groups sharing a code. One direction per group suffices. The maximum includes all outputs and all masks. Sign masks suffice by convexity. This argument explains why linear measurements can attain these particular nonlinear lower bounds.

## Three special radii and their dual certificates

Let n be 2 or 32. Use one-dimensional sample centers uᵢ = (2i+1)/(2n). Set vᵢ equal to +1 below a threshold τ and −1 above it. At the threshold choose vᵢ so that mean u v = 0. Put A = mean v / 2 and k = 1/τ − 1.

| n | τ | value at τ | A |
|---:|---:|---:|---:|
| 2 | 3/4 | −1/3 | 1/6 |
| 32 | 45/64 | 11/45 | 149/720 |

The affine function L(u)=1−u/τ=(1−u)−ku has mean absolute value 2A, since v agrees with its sign off the zero and annihilates u. Take the near edge to be 00,01 and the far edge to be 10,11.

* With m=0 and d=v(y), q=(A,A,0,0). For every input the magnitude of the near sum minus k times the far sum is at most 2A, by the weight L(y).
* With d=v(y) sign(1−2x), q=(A/2,−A/2,0,0). The near difference minus k times the far difference has weight L(y)(1−2x), of mean absolute value A.
* With d=v(x)v(y), q=(B,0,0,0), B=(2A)². The error q₀₀−k(q₀₁+q₁₀)+k²q₁₁ has weight L(y)L(x), of mean absolute value B.

These are both feasible radial points and matching dual bounds. Reflections or rotations can select any edge or corner. [local.py](local.py) checks the moment identities and all three dual norms in rational arithmetic.

## Location-dependent rules

Draw one sign pattern and periodically repeat it on the **vertex** grid with period two along both axes. Within each orbit draw uniformly. The probabilities below give every cell the same marginal law by translation.

| n | Constants (2) | Stripes (4) | Checker (2) | Odd number of minus signs (8) |
|---:|---:|---:|---:|---:|
| 2 | 1/9 | 4/9 | 4/9 | 0 |
| 32 | 0 | 1/6 | 1/3 | 1/2 |

For h(y) = E |t+r·q| we certify h(y) ≥ (2A/3) ‖y‖_K, where the gauge is the least b≥0 with y∈bK. The 16 planes t+r·q=0 split space into polyhedral cones on which h is linear. The normals span five dimensions, so these cones are pointed. Each full-dimensional cone is generated by rays at intersections of four independent planes. This finer subdivision works even with zero pattern probabilities. By subadditivity of the gauge, the inequality on all rays suffices.

[local.py](local.py) forms signed minors for all 1,820 plane quadruples and reduces primitive directions under square symmetries and independent overall signs of t and q. For each of 22 orbits and both models the [rational data](witnesses.json) exhibit feasible pixels with y=ρ times the ray. The verifier checks every pixel diamond, all five moments and ρh(ray)≥2A/3. Witness grids divide n, with entries expanded as constant subblocks. These ρ values need only be feasible. [Results](local.csv) · [LP generator](generate.py). The optional LP minimizes h_K(z) subject to z·ray=1, extracts primal pixels from inequality multipliers and rationalizes them. No floating optimality test enters the proof.

Taking expectations in (1) now gives 2A/3 for every convex average. This distribution is optimal for the one-cell expectation criterion even among arbitrary mask laws. For the two near-edge radial points above, the weighted sum of their absolute responses with weights 1/3 and 2/3 is A(|r₀+r₁|+|r₀−r₁|)/3 ≤ 2A/3 pointwise. Their smaller expectation therefore cannot exceed 2A/3.

**Matching filter.** Take two neighboring cells with a common near edge, with weights 1/3 and 2/3 respectively. In both cells retain t and the two far q coordinates. In the first also retain the near difference and predict the near sum by k times the far sum. In the second retain the near sum and predict the difference by k times the far difference. The bounds above give the very same weighted expression, hence error ≤ 2A/3 for every input. The proposed midpoint of each feasible chord works too, since its half-difference lies in K. These explicit linear predictions avoid a fiber optimization. One may combine arbitrarily many aligned disjoint pairs with nonnegative weights summing to one over pairs. This gives wide averages without claiming simultaneous attainment on all one-cell translates.

## Identical local rule

Use the common collision (t,q). Let z=Wq for the unnormalized four-point Walsh matrix. A constant mask maximizes (1) over the two constant signs at |t|+|z₀|. Each other Walsh row, tiled on the vertex grid, appears up to sign in every cell. Averaging over its two global signs gives at least |zᵢ|. Therefore a single mask achieves at least

    F(y)=max(|t|+|z₀|, |z₁|, |z₂|, |z₃|).

The unit ball of F is a diamond times a cube in these coordinates. Its 32 vertices map back by q=Wz/4 to just three orbits. It suffices to put B times each representative inside K. Then F(y)≥B‖y‖_K by convexity.

| Representative (t,q) | Feasible scale at n=2 | Feasible scale at n=32 |
|---|---:|---:|
| (0,−1,0,0,0) | B | B |
| (0,−1,−1,−1,1)/2 | 1/7 | 73/388 |
| (4,−3,1,1,1)/4 | 1/8 | 83/464 |

The first is the corner radius above. The other two scales come from witnesses 1 and 22, checked with the 32 vertex transformations in identical_check. Each is at least the corresponding B. Equality in the minimax problem follows by keeping t,q₀₁,q₁₀,q₁₁ and predicting q₀₀ by k(q₀₁+q₁₀)−k²q₁₁. Its sole error multiplies one mask vertex with magnitude at most one, so convex averaging cannot increase the bound. This completes the claim for any nonempty collection of convex averages.
