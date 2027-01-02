from pathlib import Path
d=Path('Evidence/precise/deps')
p=Path('Evidence/common/cpu/src/area_simd.cpp').read_text()
for f in ['v[k]','v[k+1]']:
 orig=f'vcvtq_u32_f32(vaddq_f32({f}, vdupq_n_f32(128.5f)))'
 alt=f'vreinterpretq_u32_s32(vmaxq_s32(vdupq_n_s32(0),vsubq_s32(vaddq_s32(vcvtmq_s32_f32({f}),vdupq_n_s32(128)),vreinterpretq_s32_u32(vcgeq_f32({f},vaddq_f32(vrndmq_f32({f}),vdupq_n_f32(.5f)))))))'
 assert p.count(orig)==1
 p=p.replace(orig,alt)
(d/'packexact.cpp').write_text(p)
p=(d/'precise.cpp').read_text()
p=p.replace('std::clamp(v + 128.5f, 0.f, 255.f)','std::clamp(double(v) + 128.5, 0., 255.)')
(d/'exact.cpp').write_text(p)
