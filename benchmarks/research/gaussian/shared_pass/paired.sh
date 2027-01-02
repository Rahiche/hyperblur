#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
py=${PYTHON:-python3}
for seed in 713219 309917; do
    for group in main fresh small hard; do
        methods=(hb hbDot same7 plain7 tight8 same8)
        if [[ $group == main || $group == fresh ]]; then
            methods+=(grid0 grid110 gridDot110 grid11)
        fi
        "$py" match.py "$1" "$2" "$3" "$group" "$seed" 4 "${methods[@]}" >"results/${group}_$seed.csv"
    done
done
