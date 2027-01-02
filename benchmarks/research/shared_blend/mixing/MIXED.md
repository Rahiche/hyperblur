# A shift-equivariant four-field construction

Use the [original model and Walsh convention](../PROOF.md). Two fixed layers on a periodic grid give a centered midpoint M and four signed bilinear contrast integrals Q per cell. Values remain in code units, C = 127.5. For a cell c and corner p, φₚ is the bilinear hat, M = mean m, Qₚ = mean d φₚ and |m|+|d|≤C pixelwise. The mask rᵥ∈[−1,1] is arbitrary at shared vertices. At output zero the target is

    C + Σ_c G_c (M_c + Σₚ Q_cp r_(c+p)),     G = g ⊗ g.

Use the normalized symmetric unimodal 23-tap g on the same even torus with sides at least 36 cells. All filters below use offsets relative to the queried output. No clipping or rounding. [Implementation](mixed.py) · [Exact arithmetic](mixbound.py) · [Results](certificate.csv)

## Why mix the fields?

Gather Uᵥₚ = Q_(v−p),p and form its four ordinary unnormalized Walsh components S,X,Y,H. Write sₚ=(−1)^(p₁+p₂), so Hᵥ=Σₚ sₚ Uᵥₚ. Inverse-transform S,X,Y and zero, then scatter back to get Q⁰. The omitted shares are

    R_cp = Q_cp − Q⁰_cp = sₚ H_(c+p)/4.

The encoder retains exactly S,X,Y and one more field

    Z_c = M_c + Σ_e K_e H_(c+e),   K = h ⊗ h / N,
    h = [a, −b, b, −a] on offsets [−1,0,1,2].

| Rule | a | b | N | λ | Checkerboard gain |
|---|---:|---:|---:|---:|---:|
| main | 4 | 9 | 256 | 1/4 | 169/64 |
| third | 1 | 3 | 32 | 5/16 | 2 |

K has zero gain for a constant H and gain α=4(a+b)²/N on a checkerboard. In particular, a contrast d constant within each cell but alternating between cells in both directions has S=X=Y=0 and H=d. Setting M=−αd cancels Z. This collision is feasible at amplitude C/(1+α), much smaller than the old checkerboard attack at C. The new field responds to that contrast even though it also passes the whole midpoint. A phase-balanced kernel suppresses checkerboard M. The proof below does not require this suppression to be exact.

All fields commute with one-cell translations. Reflecting an axis about a cell center reflects the vertex indices and changes the sign of the corresponding Walsh differences. Since h is odd about the half-step, Z transforms as an ordinary cell field. This also preserves the axial symmetry tested in the original argument. Its three-contrast-field hypothesis is essential.

## Decoder

1. Start with the usual output substituting Z for M and Q⁰ for Q. Its missing contrast is Σᵥ Dᵥ rᵥ Hᵥ/4, where δᵢ=gᵢ−g_(i−1) and D=δ⊗δ. There is also a mask-independent error from using Z.
2. Choose nonnegative pair masses Pᵢ with P_(i−1)+Pᵢ≤|δᵢ|. Sweep along the 24 vertices, repeatedly taking the smaller unused mass of two consecutive vertices from both. Average the resulting 23 pair weights with their reflection. Thus ΣP≤g₀, with equality on the five phase-balanced knots. At a cell c let β_cp=sₚ sign(D_(c+p)) r_(c+p). The share of missing contrast assigned to this group is P_(c₁) P_(c₂) Σₚ β_cp R_cp. Indeed each incident group pays its weight times sign(D) r H/4 per corner. Total assigned absolute coefficient mass before multiplication by H or r is (ΣP)². The unassigned part costs at most C[g₀²−(ΣP)²] since |H|≤C.
3. Predict each R_cp in that group by B_cp as follows. Regard corners as two-bit numbers, ⊕ as bitwise XOR, and n(c,p)=c+2p−(1,1) as the diagonal neighbor across vertex c+p. Its corner nearest c has index 3⊕p.

       u = (1−λ−4λ b²/N, −4λ ab/N, −4λ ab/N, −4λ a²/N)
       L_c = λ Z_c + (1−λ) Σₚ Q⁰_cp − Σₚⱼ u_(3⊕p⊕j) Q⁰_n(c,p),j
       B_cp = L_c/4 − Q⁰_cp

   Add Σ_c P_(c₁)P_(c₂) Σₚ β_cp B_cp to the initial output. For all outputs simultaneously, this is four separable correlations of B_cp r_(c+p) with the two possible axial filters wⱼ(i)=(−1)ʲ Pᵢ sign(δ_(i+j)). The entire decoder has access only to the four stored fields, the filter and the mask. It is affine in the mask and affine in the codes separately. Intermediate Q⁰ and B are recomputed from those fields.

## Error certificate

The cancellation used to design L is the 16-coefficient identity

    (1−λ) Σₚ R_cp = λ (Z_c−M_c) + Σₚⱼ u_(3⊕p⊕j) R_n(c,p),j .

Expand R in H. Each diagonal neighbor supplies four distinct positions in the 4×4 stencil. The nearest position must supply the matching central coefficient less the contribution from K. The other three must cancel K. The function identity in mixbound.py checks every coefficient with fractions.

Let β be the four group values and t their arithmetic mean. Substitution now gives

    Σₚ βₚ (R_cp−B_cp)
      = Σₚ [βₚ−(1−λ)t] Q_cp − λt M_c + t Σₚⱼ u_(3⊕p⊕j) Q_n(c,p),j .

The supremum divided by C for this one group follows from the pixel diamond. Neighbor cells are reflections of one another. Its value is

    mean_pixel max( |Σₚ βₚ φₚ − (1−λ)t|, |λt| )
       + 4 |t| mean_pixel |Σₚ uₚ φₚ|.

This is convex in β, so the 16 sign choices suffice. Denote their maximum by γ. Exact values are 5092819/8388608 for main and 9831441/16777216 for third. Summing the independent group bounds may overcount since nearby groups share both pixels and signs.

The remaining term is the filtered midpoint error. Write f=g∗h for ordinary discrete convolution, extending taps by zeros. Up to overall sign this term is Σᵥ f_(v₁) f_(v₂) Hᵥ/N. Bounding each H separately gives C‖f‖₁²/N. A tighter calculation expands H back into signed shares of d. At a pixel the coefficient factors along the two axes with opposite signs for the two endpoints. Thus its exact supremum is CΛ, where

    Λ = [Σᵢ mean_x |(1−x) fᵢ − x f_(i+1)|]² / N,
    x ∈ {1,3,…,63}/64.

The check in attack.py also maximizes this term directly using a zero sign field. Adding all three terms gives the uniform guarantee

    error ≤ C [ Λ + g₀² − (1−γ)(ΣP)² ].

The first pass with the coarser leakage term gave 5.39517 and 5.62312 at σ48. The tighter version gives 5.21833 and 5.20495, rounded up. The improvement also reverses the failure to separate the split lower bound on the first one-class Gaussian fit. The [certificate](certificate.csv) includes both evaluations. The two stencils are fixed across widths. Only the decoder weights depend on g. A convex interpolation of decoded knot outputs inherits the corresponding convex combination of caps.

## A lower bound without any allocation assumption

Repeat the **same** quadrant pattern q in every cell with d=Cq and constant m=Ct, |t|+‖q‖∞=1. Every continuous one-cell translation-equivariant four-field encoder, even with global access, maps this sphere to four constant fields. Borsuk–Ulam gives an antipodal collision. Independent mask signs at one output give a normalized half-gap |t|+‖(L⊗L)q‖₁. Here in one dimension

    L(a+b,a−b)ᵢ = a(gᵢ+g_(i−1))/2 + b(gᵢ−g_(i−1))/4.

Pair i with 1−i and use |a|+|b|=1. The minimum one-dimensional gain from sup norm to absolute sum is

    μ = min_{0≤u≤1} Σ_{j≥0} max(u(gⱼ+g_(j+1)), (1−u)(gⱼ−g_(j+1))/2).

Check endpoints and breakpoints. As in [the tensor argument](../PROOF.md#4-remove-reflection-symmetry), one transformed column containing a largest input entry suffices to give the two-pass lower bound μ². Thus the full four-field minimax error is at least Cμ², **1.82959** at σ48. The large gap to the construction remains. The raster attacks only bound the error of the tested decoders from below.
