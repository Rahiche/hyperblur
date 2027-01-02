# Checking the visual strength on Apple M3

The filter and MPS both received a fresh, clamped 1920×1080 BGRA8 step texture. For each strength at each of four step offsets (0, 7, 15, 23 pixels from center), the program measures a central line in both axes. It interpolates the 25.5 and 229.5 byte crossings and reports the distance between them in pixels. The midpoint is the 127.5 crossing. These are untimed standalone checks, separate from the onscreen trial.

Across 357 distinct strengths in the tested focus stacks (2,856 pairs), the median absolute difference relative to MPS was **0.319%**. The worst was **1.961%**. At strength 32, all eight measurements were exactly 82 pixels wide for both. This checks effective strength on this Mac only. It does not imply identical color, point spread, temporal behavior or a separate iPhone calibration.

With Swift 5.9 or later on a compatible Apple silicon Mac, run these commands in this folder.

```sh
swift run -c release EdgeCheck 52 54 56 12 14 16 18 20 22 24 > repeat.csv
python3 analyze.py repeat.csv
```

Pass additional level counts as arguments. The program always includes one level at 32 and the base sweeps of 4–10, 40, 42 and 44 levels. Each N-level stack spans 16 to 80 using the exact same single-precision arithmetic as the app.

## Extended check

The later repeat also includes stacks of 36, 46, 48 and 60 levels, covering additional exploratory and delivered-app trials. In [4,072 measurements across 509 strengths](more.csv), the median absolute difference in edge width was 0.284% and the largest was 2.041%. The largest midpoint displacement from the ideal edge was 0.25 pixel for HyperBlur and 0.75 pixel for MPS. The strength-32 result remained 82 pixels in both cases.

```sh
swift run -c release EdgeCheck 36 46 48 52 54 56 60 12 14 16 18 20 22 24 > more-repeat.csv
python3 analyze.py more-repeat.csv
```
