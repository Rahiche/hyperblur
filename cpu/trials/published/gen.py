# Transform scratch copies of the previous study only.
from pathlib import Path
import sys
src=Path(sys.argv[1])/'temp'
dst=Path(sys.argv[2])
p=(src/'spline.h').read_text()
p=p.replace('std::vector<double> solve(int phase = 0) {\n        int m = 5 * sigma / 4 + 1','std::vector<double> solve(int phase = 0, bool smooth=false) {\n        int m = (smooth ? 8 : 5) * sigma / 4 + (smooth ? 1 : 7)')
p=p.replace('if (std::abs(u) <= 5 * sigma)','if (smooth || std::abs(u) <= 5 * sigma)')
p=p.replace('for (double &d : y)\n            d /= tot;', '''if(smooth){
            tot=0;
            for(int i=-5*sigma;i<=5*sigma;i++)tot+=std::exp(-.5*i*i/(sigma*sigma));
            tot/=scale;
            for(int j=0;j<len;j++)if(std::abs((j-m)*4-phase)>5*sigma)y[j]=0;
        }
        for (double &d : y)
            d /= tot;''')
p=p.replace('vcvtq_n_f32_s32(vreinterpretq_s32_u32(t), 4 * N)', 'vreinterpretq_f32_u32(t)')
p=p.replace('auto pass = [&](const float *src','auto pass = [&](const float *src')
i=p.index('    void cascade(')
j=p.index('#ifdef DEEP',i)
v=p[i:j].replace('auto pass = [&](const float *src','auto pass = [&](auto isInteger, const float *src')
v=v.replace('vld1q_f32(', 'sample(').replace('            for (int i = 0; i < k; i++) {','''            auto sample=[](const float *p){
                auto v=vld1q_f32(p);
                if constexpr(decltype(isInteger)::value)return vcvtq_n_f32_s32(vreinterpretq_s32_f32(v),24);
                else return v;
            };
            for (int i = 0; i < k; i++) {''')
p=p[:i]+v+p[j:]
p=p.replace('pass(buffer.data(),','pass(std::true_type{},buffer.data(),').replace('pass(tmp,','pass(std::false_type{},tmp,').replace('pass(mid.data(),','pass(std::false_type{},mid.data(),')
p=p.replace('if (!lean || S == 16 || (again && S < 64))', 'if (!lean || S == 16)').replace('double v[243]','double v[272]')
p=p.replace('    void initRule(int phase) {','    void initRule(int phase) {')
p=p.replace('    void blur(const Kernels &ops,', '#include "strip.h"\n    void blur(const Kernels &ops,')
p=p.replace('/ spacing + 1, len =', '/ spacing + 7, len =')
(dst/'spline.h').write_text(p)
p=(src/'experiment.cpp').read_text()
p=p.replace('#include "area.h"','#include "area.h"\n#include <type_traits>\n#include <cstring>')
p=p.replace('    __attribute__((noinline)) void fix','    __attribute__((noinline)) void fix')
p=p[:p.index('    __attribute__((noinline)) void fix')]+'#include "decide.h"\n'+p[p.index('    template <int P, bool check>'):]
p=p.replace('fix(out + a * ds, x + i, y + a);','fix(out + a * ds, x + i, y + a,v);').replace('fix(b + j * ds, x, y + j);','fix(b + j * ds, x, y + j,v);')
p=p.replace('dual->reserve(q.px);','dual->reserve(q.px);')
p=p.replace('budget = w * h / 1024 + 80;', 'budget = w*h/512+120;')
p=p.replace('w * h / 1024 + 80 - budget','w*h/512+120-budget')
p=p.replace('p[2] = denseEdge;', 'p[2] = trueCount;')
p=p.replace('directCount = 0;', 'directCount = trueCount = 0; trace.clear();')
p=p.replace('threshold = .5f - 3.f / 65536.f;\n                packMany<4, true, 1>(dst, ds);', '''threshold = .5f - gate / 65536.f;
                if(gate==3)packMany<4,true,1>(dst,ds);
                else if(gate==5)packMany<4,true,2>(dst,ds);
                else packMany<4,true,3>(dst,ds);''')
i=p.index('    const int wide = s >= 32 ?')
j=p.index('    } catch (...)',i)
p=p[:i]+'''    constexpr int full = 16 | 128 | 512 | 4096 | 2 | (1<<19) | (1<<20) | (1<<21);
    constexpr int again=1<<27, three=2048;
    if (id<0||id>=16||s<32) return nullptr;
    try {
        auto *ret=new hb::Experiment(w,h,s,full|again|three);
        ret->select(id);
        return ret;
'''+p[j:]
p=p.replace('void counters(void *p, int *x)', 'int dump(void *p,double* dst){return ((hb::Experiment*)p)->dump(dst);}\nvoid counters(void *p, int *x)')
(dst/'experiment.cpp').write_text(p)
p=Path('../challenge/pairs.h').read_text().replace('fix(out + k * ds, x + j, y + k);','fix(out + k * ds, x + j, y + k,v[k][j]);')
(dst/'pairs.h').write_text(p)
