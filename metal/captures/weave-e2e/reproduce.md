
## Reproduce

From the repository root, verify the [saved timings and image scores](../../../benchmarks/results/weave/impeller) using Python 3.10+ with the standard library.

```sh
python3 -B benchmarks/weave/verify_pass.py
```

For new measurements use a compatible Apple silicon Mac with Xcode and Flutter. The [runner](../../../benchmarks/weave/run.py) generates the isolated profile app under the user cache. Select **On chip** in the top row of the preview for the snapshot path. Use **Test flicker** to cycle the patterns. The separate **Metal lab** button opens the earlier pan experiment. Close the preview before timing.

```sh
lab=benchmarks/weave/run.py
python3 "$lab" build
python3 "$lab" play --width 1920
```

The direct path takes over the whole pass. Run it in the actual Flutter window without preview controls. The command below cycles the five methods at matched poses. All timing runs use four SIMD groups per tile and three rounds.

```sh
methods=chip,stable,minimax,engine,enginePaint
for seed in 812 204 548
do
  python3 "$lab" live --width 3840 --methods "$methods" --paired --metal --direct \
    --samples 80 --seed "$seed" --name "end-city-$seed"
done
python3 -B benchmarks/weave/pass_report.py build/weave/end-city-{812,204,548}
python3 "$lab" live --width 3840 --methods "$methods" --paired --metal --direct \
  --scene 1 --samples 80 --seed 204 --name end-tide2
python3 "$lab" live --width 1920 --methods "$methods" --paired --metal --direct \
  --samples 80 --name end-hd
python3 "$lab" live --width 3840 --methods "$methods" --paired --metal \
  --samples 80 --seed 204 --name end-image2
python3 "$lab" live --width 3840 --methods "$methods" --direct --samples 80 --name end-fps
python3 -B benchmarks/weave/live_report.py build/weave/end-fps
```

For the separate quality and motion tests, install NumPy, SciPy and Pillow in the Python environment used for scoring.

```sh
python3 "$lab" quality --width 3840 --methods "$methods" --direct --name end-quality
python3 -B benchmarks/weave/report.py build/weave/end-quality
python3 "$lab" fine --width 3840 --methods "$methods" --direct --name end-fine
python3 -B benchmarks/weave/live_report.py build/weave/end-fine
```
