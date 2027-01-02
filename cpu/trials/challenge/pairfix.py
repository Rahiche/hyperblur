from pathlib import Path
import sys
a=Path(sys.argv[1])
p=(a/'pairs1.h').read_text().replace('template<bool centered>','template<bool centered,int extra=0>')
p=p.replace('best,u[i]&','best,(u[i]+uint32_t(extra))&').replace('best)==0','best)<=2*extra')
r=p.index('    F sum[4]');s=p.index('    U best')
p=p[:p.index('template<bool centered')]+'''template<bool centered>
__attribute__((always_inline)) inline void compute(const float *row,int pitch,int x,F* v) {
'''+p[r:s].replace('    F v[16];','')+'''
}
template<bool centered>
__attribute__((noinline)) void repair(const float*row,int pitch,Byte*out,int ds,int x,int y){
    F v[16];
    compute<centered>(row,pitch,x,v);
    for(int k=0;k<16;k++)for(int j=0;j<4;j++)
        if(std::abs(std::round(v[k][j])-v[k][j])>=threshold)fix(out+k*ds,x+j,y+k);
}
'''+p[p.index('template<bool centered'):r]+'''    F v[16];compute<centered>(row,pitch,x,v);
'''+p[s:p.index('        for(int k=0;k<16;k++)for')]+'''        repair<centered>(row,pitch,out,ds,x,y);
    }
}
'''
Path('pairs.h').write_text(p)
p=(a/'new.cpp').read_text().replace('pair16<true>','pair16<true,extra>').replace('pair16<false>','pair16<false,extra>').replace('if((mode&PAIR)&&s==16','if(extra>=0&&(mode&PAIR)&&s==16')
p=p.replace('        big,big|again|lt|three,big|again|three};','''        efficient|balance|three,efficient|balance|prog|three,big|again|three,
        big|again|lt|(1<<23),efficient|balance|prog|three|(1<<23),big|(1<<23),
        (big^pair)|again|lt,pre|projY|bare|(1<<25)|(1<<26)|pair|center|three};''')
p=p.replace('        line[col] = Byte','''        if((mode&RETAIN_EDGE)&&(col<4||col>=4*w-4||y==0||y==h-1)&&edgeQueries<8&&std::abs(value-std::floor(value)-.5)<.000015){
            edgeQueries++;
            value=sourcePoint(col/4,y,col%4);
        }
        line[col] = Byte''')
p=p.replace('low = 32,','').replace('slow = 1024,','').replace('thin = 8192,\n                  variance = 16384;', 'thin = 8192;')
(a/'new.cpp').write_text(p)
