#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
t=$1
s="$t/SlidingConv"
object="$t/obj"
mkdir -p "$object"
flags=(-O3 -DNDEBUG -std=c++17 -mcpu=native -I"$s" -I"$t/H/include" -I"$t/cvbuild" -I"$t/opencv-4.10.0/include" -I"$t/opencv-4.10.0/modules/core/include")
if [[ ! -f "$object/ready" ]]; then
    clang++ "${flags[@]}" -x c++-header "$t/H/include/Halide.h" -o "$object/h.pch"
    for file in "$s"/recfilter/*.cpp "$s"/src/*.cpp; do
        name=$(basename "$file" .cpp)
        if [[ ! -e "$object/$name.o" ]]; then
            clang++ "${flags[@]}" -include-pch "$object/h.pch" -c "$file" -o "$object/$name.o"
        fi
    done
    touch "$object/ready"
fi
clang++ "${flags[@]}" -include-pch "$object/h.pch" "${SLIDING:-sliding.cpp}" "$object"/*.o "$t/cvbuild/lib/libopencv_core.a" -L"$t/H/lib" -lHalide -Wl,-rpath,"$t/H/lib" -framework Accelerate -lz -Wl,-stack_size,0x8000000 -o "${TARGET:-$t/slide-new}"
