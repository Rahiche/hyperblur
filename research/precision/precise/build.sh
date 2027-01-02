#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p deps
grab(){
 if ! [ -f "deps/$1" ];then curl -fsSL --retry 4 --max-time 120 "$2" -o "deps/$1"; fi
 echo "$3  deps/$1" | shasum -a 256 -c -
}
grab ij.jar https://repo.maven.apache.org/maven2/net/imagej/ij/1.54p/ij-1.54p.jar 2e1a09961dfb41cee66ddc821b2577a41a072566ce45a49bae69267099741e20
grab Accurate_Gaussian_Blur.java https://wsr.imagej.net/ij/ij/ij/plugins/download/Accurate_Gaussian_Blur.java f98e408848db6e135abf5056da07cf2e4d8f9b93075816b9e700da8573e886be
grab CImg.h https://raw.githubusercontent.com/GreycLab/CImg/v.3.5.5/CImg.h 7f2bac2eed4944a70f9f97682bdf8ce5975e856eb2ad8965cd3a25b7cf2bae28
javac -cp deps/ij.jar -d deps deps/Accurate_Gaussian_Blur.java Trial.java
cd deps
b=../../common/cpu
cc=(clang++ -O3 -std=c++17 -ffp-contract=off -fPIC -fvisibility=hidden -I"$b/include" -I"$b/src" -DHYPERBLUR_SHARED -DHYPERBLUR_BUILD)
"${cc[@]}" -c "$b"/src/{area,area_simd,hyperblur}.cpp
for k in precise plain skip;do
 case "$k" in
 precise) cp "$b/src/precision.cpp" "$k.cpp";;
 plain) sed 's/exp(.25 \* d \* d)/exp(0.0 * d * d)/' "$b/src/precision.cpp" >"$k.cpp";;
 skip) sed 's/< .001)/< 0.)/' "$b/src/precision.cpp" >"$k.cpp";;
 esac
 "${cc[@]}" -shared "$k.cpp" area.o area_simd.o hyperblur.o -o "$k.so"
done
clang++ -std=c++17 -fPIC -shared -O3 -ffp-contract=off -I. ../methods.cpp -o methods.so
