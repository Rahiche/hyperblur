#!/bin/bash
# Small Apple Silicon build. Does not require third-party benchmark code or photos.
set -euo pipefail
cd "$(dirname "$0")"
export PYTHONDONTWRITEBYTECODE=1
export PYTHON=${PYTHON:-python3}
mkdir "${1:?new absolute scratch directory}"
t=$(cd "$1" && pwd)
b=$t/previous
r=$t/pass
bash ../published/build.sh "$b"
bash ../authors/guard.sh "$b" "$t" edge
bash build.sh "$t" "$b" "$r"
bash ladder.sh "$t" "$b" "$r"
bash transfer.sh "$t" "$b" "$r"
