# Light Run · independent layers on Apple M3

This local Mac GPU benchmark tests how much processing fits in one frame. The hosted interactive app can report actual display timing separately. A 60 Hz frame allows 16.667 ms and a 120 Hz frame allows 8.333 ms.

## Results

| Layers at 1920×1080 | Strength | Target | Filter | Median GPU ms | p95 GPU ms | Over budget |
|---:|---:|---:|---|---:|---:|---:|
| 5 | 32 | 120 | HyperBlur | 8.120 | 10.621 | 94/192 |
| 5 | 32 | 120 | MPS | 8.666 | 10.822 | 117/192 |
| 10 | 32 | 60 | HyperBlur | 16.549 | 18.920 | 88/192 |
| 10 | 32 | 60 | MPS | 17.324 | 19.908 | 147/192 |
| 9 | 64 | 60 | HyperBlur | 14.699 | 16.172 | 0/64 |
| 9 | 64 | 60 | MPS | 15.325 | 17.337 | 9/64 |

At ten layers, HyperBlur had the lower median GPU duration in 22 of 24 paired eight-frame blocks. In run A the GPU medians were 16.352 and 17.071 ms. In run B both exceeded the 60 Hz budget, at 16.781 and 17.641 ms. The five- and ten-layer rows pool both runs. The nine-layer strength 64 case is one exploratory run. See [Summary.csv](Summary.csv) for every load, including the initial sweep and 4K sources.

The results demonstrate GPU headroom under the tested conditions. A median below the threshold can coexist with many over-budget frames. These measurements alone cannot demonstrate smooth sustained delivery at the target rate. The Mac had other graphical apps open. The OS thermal state was nominal during all measured frames.

## Method

Each frame regenerates every Light Run layer from scene time plus a distinct offset in increments of 0.371 seconds. The selected filter processes each whole layer, using one matching strength and clamped edges on private BGRA8 textures. Every blurred layer contributes to the reflection via a running mean. The last sharp layer and the averaged reflection feed the 24-bubble glass composite at 1920×1080. The sharp input and blend scratch textures are reused in queue order. This is a stress test. For a production scene with a single shared linear blur and a simple average, combining layers before filtering may save work.

Each method executes all passes in one command buffer on one serial Metal queue and waits for completion. GPU time is the difference of the completed command buffer's end and start timestamps. The serial wall duration additionally includes CPU encoding and synchronization. The test omits live controls, drawable acquisition and presentation. It warms each method for 12 frames per load and alternates which method goes first in each pair of blocks. A pair uses matching simulation steps. The scripts check all 1,152 pairs. The p95 uses nearest rank.

## Repeat on an Apple silicon Mac

From this folder, use a dedicated output directory and keep other GPU use stable.

```sh
out=$(mktemp -d)
run=HyperBlurMetal/Examples/Glass/Checks/threshold.sh
"$run" 1920 1080 32 4 5 1 4 6 8 10 12 14 16 18 > "$out/initial.csv"
"$run" 1920 1080 32 12 8 5 10 9 11 6 > "$out/confirmA.csv"
"$run" 1920 1080 32 12 8 10 5 > "$out/confirmB.csv"
"$run" 1920 1080 64 8 8 5 10 9 > "$out/strong.csv"
"$run" 3840 2160 32 6 6 1 2 3 > "$out/uhd.csv"
cp summarize.py "$out/"
python3 "$out/summarize.py"
python3 stats.py "$out/confirmA.csv" "$out/confirmB.csv" "$out/strong.csv"
```

The numeric arguments are source width and height, strength, number of rounds, steps per method per round and layer counts. The script uses the local Swift package and requires the Swift command line tools with the Metal and Metal Performance Shaders frameworks.
