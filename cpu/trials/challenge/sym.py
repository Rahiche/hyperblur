from pathlib import Path
import sys
a=Path(sys.argv[1])
p=(a/'correction1.h').read_text()
p=p.replace('void symProject(const Byte* src,int ss){','''template<int block> void symProject(const Byte* src,int ss){
    int spacing=block?block:s;''')
p=p.replace('for(int k=1;k<s/2;k++)','for(int k=1;k<spacing/2;k++)').replace('z=read(s-k)','z=read(spacing-k)').replace('read(s/2)','read(spacing/2)').replace('table[s/2][i]','table[spacing/2][i]').replace('val,1.f/s','val,1.f/spacing')
p=p.replace('            for(int t=0;t<std::min(2,w-x);t++){','''            if constexpr(block==16){
               if(x+1<w&&b>=-1&&b<=n-9){
                   #pragma clang loop unroll(full)
                   for(int t=0;t<2;t++){
                       F u=cv(vreinterpretq_s16_u16(vsubl_u8(mid,vdup_n_u8(128))),t);
                       F v=cv(vreinterpretq_s16_u16(vsubl_u8(c0,vdup_n_u8(128))),t);
                       auto dst=q.rows.data()+4*((x+t)*py+b+1);
                       #pragma clang loop unroll(full)
                       for(int i=0;i<4;i++){
                           F a=vfmaq_n_f32(e[i][t],u,table[8][i]);
                           F left=a+o[i][t];
                           if(i==3)left+=v;
                           vst1q_f32(dst+4*i,vfmaq_n_f32(vld1q_f32(dst+4*i),left,1.f/16));
                           vst1q_f32(dst+4*(7-i),vfmaq_n_f32(vld1q_f32(dst+4*(7-i)),a-o[i][t],1.f/16));
                       }
                   }
                   continue;
               }
            }
            for(int t=0;t<std::min(2,w-x);t++){''')
Path('correction.h').write_text(p)
p=(a/'new.cpp').read_text().replace('if(mode&SYMPROJ)symProject(src,ss);','if(mode&SYMPROJ){if(s==16)symProject<16>(src,ss);else symProject<0>(src,ss);}')
p=p.replace('if(extra>=0&&(mode&PAIR)','if constexpr(extra>=0)if((mode&PAIR)')
(a/'new.cpp').write_text(p)
p=(a/'new.cpp').read_text()
p=p.replace('        if (mode & 8)\n            fx<16>(q.transposed.data()', '''        if((mode&PAIR)&&s==16){
            const int full=w/16;
            auto src=q.transposed.data();auto dst=q.rows.data();
            for(int i=0;i<full;i++){
                auto a=src+4*(i+1)*py;
                for(int j=0;j<py;j++){
                    F v[16];compute<true>(a,py*4,j*4,v);
                    #pragma clang loop unroll(full)
                    for(int k=0;k<16;k++)vst1q_f32(dst+4*(j*w+i*16+k),v[k]);
                }
            }
            if(w%16){
                for(int j=0;j<py;j++){
                    F v[16];compute<true>(src+4*(full+1)*py,py*4,j*4,v);
                    for(int k=0;k<w%16;k++)vst1q_f32(dst+4*(j*w+full*16+k),v[k]);
                }
            }
        }else if (mode & 8)
            fx<16>(q.transposed.data()''')
(a/'new.cpp').write_text(p)
