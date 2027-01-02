# Storage and accuracy for adjustable blur

For this family, **four fixed blur samples suffice with signed coefficients and a positive final kernel. Six are necessary and sufficient if the answer must stay within the sampled range.** The tolerance is two brightness levels on a 0–255 scale. Even a content-dependent convex blend can fail with five fixed samples. Both results hold at a single pixel on the common grid with ideal responses, before output rounding.

[Explore the six binary patches](Witnesses.html). Each patch requires an anchor in its own disjoint interval. Picking five anchors leaves at least one patch too dark by more than 2.0527 codes. This is a follow-up discovered during review. It removes the earlier requirement that the convex weights reproduce the requested variance. The original four-sample construction still reproduces that variance exactly. The missing-interval result was checked by two separate integer programs.

| Model | Checked conclusion | Critical restriction |
|---|---|---|
| Three continuous scalar features | Worst error exceeds 3.23630129 | A single continuous map before a later query, real input cube, no extra decoder data |
| Four fixed target blurs | Worst error between 1.856748 and 1.856778 | Specified bank, signed weights, exact arithmetic |
| Four fixed target blurs with centered binary16 stores | Error below 1.943250 | Two nearest stores, other operations exact |
| General positive 2D filters | Four suffice below 0.974064 | New construction, no claim of separability or hardware speed |
| Convex mixture of exact target blurs | Exactly six at tolerance two | Common bank, exact responses. The lower bound permits arbitrary reads and adaptive weights |

The four-coordinate lower bound is about information, not bytes. On finite byte inputs, one unrestricted real index and arbitrary decoding defeat that statement. With affine decoding, even black-and-white patches force the full lower bound. The separate 11-bit minimum applies only to uniform final-field quantization of the specific four-sample design. The mixed kernel stays positive in exact arithmetic. After quantization, individual impulse outputs can go slightly below zero. Clamping to the permitted range is safe for the scalar error but does not restore linearity.

## Device measurements

[Timing and memory results](Systems/REPORT.md) · [Measured GPU paths](../Level%20Lab%20120%20-%20iPad/Research/Findings.md)

Run `make replay` at the repository root to check the four-response tables, six-response bounds, alternate kernels and device timings.
