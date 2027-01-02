#!/bin/bash
# Run from an unlocked desktop. Keep the app visible without moving or resizing it.
set -eu
cd "$(dirname "$0")"
out="$(mktemp -d "$PWD/Measurements/local.XXXXXX")"
printf 'Results directory is %s\n' "$out"
app="Glass Harbor Stress.app/Contents/MacOS/Glass Harbor"
run() {
  GLASS_FRAMES="$out/$1.csv" STRESS_LEVELS="$2" STRESS_SECONDS="$3" STRESS_WARMUP="$4" "$app"
  python3 summarize.py "$out/$1.csv" | tee "$out/$1-summary.csv"
}
case "${1:-confirm}" in
  pilot)
    run check 7 0.6 0.3
    run sweep 8,12,16,20,24,28,32,36,40,44,48 0.9 0.48 ;;
  confirm)
    run confirmA 42,44 3.6 1
    run confirmB 44,42,48,52,56,60 2 0.65
    run finalA 52,54,56 2.5 0.75
    run finalB 56,54,52 2.5 0.75
    python3 pooled.py "$out/finalA.csv" "$out/finalB.csv" | tee "$out/Pooled.csv" ;;
  *) printf 'Use pilot or confirm.\n'; exit 1 ;;
esac
