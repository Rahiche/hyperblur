set -eu
cd Evidence/precise/deps
b=../../common/cpu
cc=(clang++ -O3 -std=c++17 -ffp-contract=off -fPIC -fvisibility=hidden -I"$b/include" -I"$b/src" -DHYPERBLUR_SHARED -DHYPERBLUR_BUILD)
sed 's/exp(.25 \* d \* d)/exp(.236782839687907 * d * d)/' precise.cpp >star.cpp
sed 's/< .001)/< .0001)/' precise.cpp >small.cpp
sed -e 's/vcvtq_u32_f32(vaddq_f32(v\[k\], vdupq_n_f32(128.5f)))/vreinterpretq_u32_s32(vmaxq_s32(vdupq_n_s32(0),vaddq_s32(vcvtnq_s32_f32(v[k]),vdupq_n_s32(128))))/' -e 's/vcvtq_u32_f32(vaddq_f32(v\[k+1\], vdupq_n_f32(128.5f)))/vreinterpretq_u32_s32(vmaxq_s32(vdupq_n_s32(0),vaddq_s32(vcvtnq_s32_f32(v[k+1]),vdupq_n_s32(128))))/' "$b/src/area_simd.cpp" > pack.cpp
grep vcvtnq pack.cpp
for k in star small;do "${cc[@]}" -shared "$k.cpp" area.o area_simd.o hyperblur.o -o "$k.so";done
"${cc[@]}" -shared precise.cpp area.o pack.cpp hyperblur.o -o pack.so
