import sys
from pathlib import Path
a=Path(sys.argv[1])
p=(a/'before.cpp').read_text()
p=p.replace('    int refine = 0;', '#include "correction.h"\n    int refine = 0;')
p=p.replace('double value = dual->eval', 'double value = (mode&QUERY)?query(col/4,y,col%4):dual->eval')
p=p.replace('        mode = flags;', '        mode = flags; if(mode&QUERY)prepare(sigma);')
p=p.replace('            if (mode & 8)\n                fx<16>(q.rows.data(), py, q.grid.data(), q.px, q.blur_x);','''            if(mode&PROJ_Y)keep.swap(q.rows);
            const float*rows=(mode&PROJ_Y)?keep.data():q.rows.data();
            if(mode&PROJECT_BOTH){
                fx<16>(rows,py,aux.data(),q.px,projectX);
                // aux is Y-major. y blur first retains the transpose used in point queries.
                fx<16>(aux.data(),q.px,q.grid.data(),py,q.blur_y);
                fx<16>(q.grid.data(),py,q.transposed.data(),q.px,coarseX);
                // Last result is Y-major, restore X-major for expansion.
                for(int i=0;i<q.px;i++)for(int j=0;j<py;j++){
                    vst1q_f32(keep.data()+4*(i*py+j),vld1q_f32(aux.data()+4*(j*q.px+i)));
                    vst1q_f32(q.grid.data()+4*(i*py+j),vld1q_f32(q.transposed.data()+4*(j*q.px+i)));
                }
                q.transposed.swap(q.grid);
            }
            else if (mode & 8)
                fx<16>(rows, py, q.grid.data(), q.px, q.blur_x);''').replace('q.ops.filter(q.rows.data(), py, q.grid.data()', 'q.ops.filter(rows, py, q.grid.data()')
p=p.replace('            if (mode & 8)\n                fx<16>(q.grid.data()', '            if(mode&PROJECT_BOTH){} else if (mode & 8)\n                fx<16>(q.grid.data()')
p=p.replace('    const int options[] = {stream | vectorEdge,','''    const int kd=1<<15,query=1<<16,both=1<<17,projY=1<<18,quick=1<<19,pair=1<<20,center=1<<21;
    const int pre=stream|query|gate, edge=pre|vectorEdge|thin;
    const int light=main^screen;
    const int options[] = {
        edge|kd,edge,edge|projY,edge|both,pre|both|bare,pre|kd|bare,
        light|gate|bare,light|gate|bare|quick,light|gate|bare|quick|pair,
        light|gate|bare|quick|pair|center,
        stream | vectorEdge,''')
p=p.replace('if (id < 0 || id >= int(sizeof(options) / sizeof(int)))','if (id < 0 || id >= 10)')
(a/'new.cpp').write_text(p)
(a/'new.h').write_text((a/'before.h').read_text())
p=p.replace('    template <int P, bool check = false', '''#include "pairs.h"
    template <int P, bool check = false''')
p=p.replace('            int n = count >= P ? P : 1;', '''            if((mode&PAIR)&&s==16&&count==16&&budget>0) {
              if(mode&CENTER)for(int x=0;x<pitch;x+=4)pair16<true>(a,pitch,b,ds,x,y);
              else for(int x=0;x<pitch;x+=4)pair16<false>(a,pitch,b,ds,x,y);
              y+=16;continue;
            }
            int n = count >= P ? P : 1;''')
p=p.replace('        mode = flags;','        mode = flags; mirror();')
(a/'new.cpp').write_text(p)
