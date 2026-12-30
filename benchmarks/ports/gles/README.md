# Synchronized Android rendering

A native Kotlin and OpenGL ES 3 application runs in landscape on physical phones. It uses the package shader sources, fitted coefficients and full-size city and mountain layers. The final shader draws a moving liquid pair in each of 50 cells. Its layout, lighting and depth animation differ from the Flutter scene. Compare methods inside this harness.

From the repository root, with the Android SDK and Gradle wrapper available, build and run on an authorized Test Lab project.

```sh
bash benchmarks/ports/gles/build.sh
gcloud firebase test android run --project="$PROJECT" --type game-loop \
  --app=build/ports/glass.apk --scenario-numbers=1 \
  --device=model=a14xm,version=34,locale=en,orientation=landscape \
  --timeout=10m --no-performance-metrics --no-record-video --num-flaky-test-attempts=0
python3 -B benchmarks/ports/gles/report.py
```

Other physical axes use caiman and a05s on API 35. The app requests the highest same-size display mode. All intermediates are RGBA8. Each round shuffles all methods and endpoints. We report medians of five round medians with 16 warm-up frames and 84 measured frames per condition. The same 1/60-second steps drive each trial. Before timing, wait for preceding work. Then measure from the CPU issuing the first command through a final `glFinish`. This is synchronized wall time including submission, driver and waits. It excludes the following buffer swap. It cannot stand in for asynchronous presentation rate, hardware timer queries or power.

Preparation draws a new mask and creates five filtered bands. The full endpoint repeats that work then also draws the full-size composite and animated glass to the default framebuffer. The clear control only exists at the full endpoint. The preparation and full measurements use separate trials. Avoid subtracting the two medians to estimate a single pass. Initialization timings include one-time driver costs. Untimed readbacks check twelve five-band outputs against dense, with random masks on the last four. Two poses also compare every RGB component in the default framebuffer against dense. Each triple stores maximum absolute error, total absolute error and number of components.

The original startup attempt accessed the insets controller before attaching a view and yielded no valid samples. Only completed runs with the corrected startup sequence are in the report.
