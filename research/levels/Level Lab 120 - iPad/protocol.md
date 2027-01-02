# Testing for 90 and 120 fps on an iPad Pro

Goal for the same scene and settings on the physical M1 iPad Pro at 120 Hz

* 12-bit ≤90 displayed fps. 13-bit ≥119.5 fps with p95 under 8.5 ms. Also flag any gaps over 10.42 ms. Only call a run clean if there are zero such gaps.
* Use the original moving two-photo 1080p effect and the same measured 7 vs 6 blur levels. Allow queue and grid changes for the entire pair together. No sleeps, caps, forced skips, no extra workloads on only one side. Keep the normal render queue as a control. Record queue backpressure and empty presentations separately.
* Inspect short sweeps first. Repeat any crossover with live matched blocks in both orders. Save all results, including regressions. Never use a single best burst to represent a run.

### Changes during the search

The first sweep retained the normal three-frame queue. A second sweep used two drawables. A third used nonblocking admission with at most one GPU command buffer in flight, so each new effect responds to the latest input and no work queues behind an unfinished frame. A fourth tested CAMetalDisplayLink with a requested latency of one frame. The fifth tested the same one-command policy as the third with a localized readout refresh. Intervals near the 4 Hz refresh of the SwiftUI readout had shown late callbacks. Keep the readout visible and updating in all trials.
At 1040 × 585 the fifth sweep reached 59.97 and 119.93 fps. Repeat at 1040 for two sets of four six-second blocks, one in each order. Record the forward pair after timing. Then repeat at the same grid using three slots as control.

### Later checks, after adding shared input loads

The initial four unshared trials are reported as an early set. Retest and handoff used the final executable. In handoff the first 13-bit block dipped to 93.70 fps and the second recovered to 119.93. Run one more BAAB then one ABBA comparison on the same grid, five seconds per block, separating them by ten seconds at rest. Report all four follow-ups as a group, plus the union of the early and later unshared measurements at 1040. Keep shared inputs and other policies separate. The choice to repeat followed an outlier. It cannot erase that outlier.
