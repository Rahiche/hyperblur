# Holdout plan, frozen before the four holdout runs

For the same M1 GPU and release binary, both alternatives share horizontal input reads. Fit the median of per-pose differences sixShared minus fourShared in the full pipeline by ordinary least squares on the four 1920-output calibration grids in matchedA and matchedB. The explanatory variable is grid area divided by output area. The 4K observations in matchedU/V were already known and informed the decision to check this relation. They are excluded from the fit and from the held-out evaluation.

Predicted saving in ms at width w and grid g equals (w/1920)² × (4.10428142 × (g/w)² − 0.31656178). Select four above g/w = 0.27772225 and six below. This is a device and implementation heuristic. It is not part of the proof.

Test the predictions at 2560 output with grid widths 512,640,704,720,768,896,1280 and 3840 output with 768,960,1056,1088,1152,1280,1440. Use 32 rounds each way for each stage. Report the number of correct choices, the maximum cost of a wrong choice, losses against the faster observed choice per setting, and the performance of always choosing four or always choosing six. Retain all results, including points close to a tie. Do not refit on the holdout.
