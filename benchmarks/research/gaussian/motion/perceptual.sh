#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
for scene in neon library rail sweep; do
    names=(default a_4_8 tier3 ass0 skip)
    if [[ $scene == sweep ]]; then names=(default a_4_8 ass384 skip);fi
    for method in "${names[@]}"; do
        ffmpeg -v error -filter_complex_threads 1 -framerate 60 -i "$1/assets/$scene/$method/%d.png" -framerate 60 -i "$1/assets/$scene/gauss/%d.png" -filter_complex "[0:v]format=yuv420p[a];[1:v]format=yuv420p[b];[a][b]libvmaf=n_threads=1:feature=name=float_ssim:log_fmt=json:log_path=results/${scene}_$method.json" -f null -
    done
done
