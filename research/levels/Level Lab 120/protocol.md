# Presentation test protocol · Level Lab 120

Before reading the iPhone sweep, the planned comparison is the original 19-tap FP32 implementation from Level Lab. At every setting keep the moving scene, storage format, drawable size, animation speed, timing callbacks and output size identical. The 12-bit version uses seven levels and the 13-bit version uses six. Never add sleeps, intentional misses, extra shader work or an FPS limiter to one method.

* Survey the physical 120 Hz display with a 4K source and output texture and 11 blur-grid widths. The order alternates which algorithm goes first at each width. Collect both modes for 2.1 seconds each after 0.72 seconds of warm-up.
* Use a promising region for paired follow-up measurements. Check a central width with its nearest neighbors at ±16 pixels. Use two 4-second blocks per algorithm per width and reverse the order on another run. Prefer a fresh longer check at the chosen setting. If necessary, expand the search by changing the grid range or output size for both versions together.
* Count only positive presentedTime values. Pool frame intervals within blocks, never across a switch. Report empty timestamps, backpressure, command errors and the number of gaps longer than 10.42 ms (1.25 times the nominal 120 Hz period). A long interval is not necessarily a submitted frame that failed to display.
* Treat at least 119.5 presented fps with a p95 interval under 8.5 ms as near the 120 Hz ceiling. Reserve a clean hold for blocks with no long intervals. Seek a repeatable gap, preferably a 12-bit rate below 115 fps. Report all runs, including failed settings. Use the display ceiling of about 119.98 fps on the phone when interpreting the threshold.
* For replay, after the live test finishes, render source poses from the first measured block of each mode at the chosen setting using logged animation targets. Preserve the actual spacing of visible frames. Use the same time expansion on both sides. Log the frame times before starting the encoder.

## Follow-ups

The confirmation uses 992 × 558 at 1080p. Chosen after the two follow-ups, it gets five seconds of warm-up and five seconds measured per block, in 12/13/13/12 order. Include the total at this setting regardless of outcome.

The first 2.5 seconds of the confirmation were smooth on both versions. Repeat at the same setting, reversing the order, and record each mode’s second measured block for a warmed-up comparison. Report both clips and include this run in the pooled result.
