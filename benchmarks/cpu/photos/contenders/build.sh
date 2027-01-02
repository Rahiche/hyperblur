#!/usr/bin/env bash
# From repository root, with a separate output directory.
set -euo pipefail
d=benchmarks/cpu/photos/contenders
out=${1:?Pass an external build directory}
mkdir -p "$out"
cmake -S native/cpu -B "$out/cpu" -G Ninja -DBUILD_SHARED_LIBS=ON \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_CXX_COMPILER=clang++ -DCMAKE_C_COMPILER=clang \
  -DCMAKE_CXX_FLAGS_RELEASE="-O3 -DNDEBUG -march=native"
cmake --build "$out/cpu"
ctest --test-dir "$out/cpu" --output-on-failure
fetch() {
  if [ ! -s "$out/$1" ]; then curl -fLsS --retry 3 "$2" -o "$out/$1"; fi
  echo "$3  $out/$1" | sha256sum -c -
}
fetch ij.jar https://repo.maven.apache.org/maven2/net/imagej/ij/1.54p/ij-1.54p.jar \
  2e1a09961dfb41cee66ddc821b2577a41a072566ce45a49bae69267099741e20
fetch CImg.h https://raw.githubusercontent.com/GreycLab/CImg/v.3.5.5/CImg.h \
  7f2bac2eed4944a70f9f97682bdf8ce5975e856eb2ad8965cd3a25b7cf2bae28
javac -cp "$out/ij.jar" -d "$out" "$d/PhotoBlur.java"
flags=(-O3 -DNDEBUG -march=native -std=c++17 -fPIC -shared)
clang++ "${flags[@]}" "$d/pyramid.cpp" -o "$out/pyramid.so"
clang++ "${flags[@]}" -I"$out" "$d/recursive.cpp" -lavfilter -lavutil -o "$out/recursive.so"
cp "$d/adapter.rs" "$d/Cargo.toml" "$out"
if [ -f "$d/Cargo.lock" ]; then cp "$d/Cargo.lock" "$out"; fi
(cd "$out" && RUSTFLAGS="-C target-cpu=native" cargo build --release)
cp "$out/target/release/libphoto_blur_adapter.so" "$out/rust.so"
