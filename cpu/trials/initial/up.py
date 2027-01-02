import sys
from pathlib import Path
d=Path(sys.argv[1])
p=Path('spline.h')
a=(d/'spline_v2.h').read_text().replace('std::array<Rule,4> masks;', 'std::array<Rule,4> masks{};\nstd::array<Rule,8> masks8{};\n').replace('std::vector<Folded> xx,yy;', 'std::vector<Folded> xx,yy,xx8,yy8;')
a=a.replace('Folded fold(int i,int n){\n    auto&a=masks[i%4];\n    int f=guard+i/4-a.center','Folded fold(int i,int n,bool wide=false){\n    auto&a=wide?masks8[i%8]:masks[i%4];\n    int f=(wide?3+i/8:guard+i/4)-a.center')
a=a.replace('for(int phase:{0,4})','for(int phase=0;phase<8;phase++)').replace('for(double a:d)z[phase/4].push_back(float(a/total));','''auto&u=masks8[phase];u.center=m;
      for(double a:d){u.tap.push_back(a/total);if(phase%4==0)z[phase/4].push_back(float(a/total));}''')
a=a.replace('    auto fill=[&]', '''    for(int i=0;i<w;i++)xx8.push_back(fold(i,nx8,true));
    for(int i=0;i<h;i++)yy8.push_back(fold(i,ny8,true));
    auto fill=[&]''')
a=a.replace('double eval(int x,int y,int channel,double &bound){\n    auto &a=xx[x],&b=yy[y];','''double eval(int x,int y,int channel,double &bound,bool wide=false){
    auto &a=wide?xx8[x]:xx[x],&b=wide?yy8[y]:yy[y];
    auto *f=wide?coarser.data():buffer.data();
    int sp=wide?py8:py;''').replace('const auto* u=buffer.data()+4*((i+a.first)*py+b.first)+channel;', 'const auto* u=f+4*((i+a.first)*sp+b.first)+channel;')
a=a.replace('       double d=0;\n       for(int j=0;j<(int)b.v.size();j++)d+=b.v[j]*u[4*j];', '''       double p=0,q=0,r=0,s=0;
       int j=0;
       for(;j+3<(int)b.v.size();j+=4){
         p=std::fma(b.v[j],double(u[4*j]),p);
         q=std::fma(b.v[j+1],double(u[4*j+4]),q);
         r=std::fma(b.v[j+2],double(u[4*j+8]),r);
         s=std::fma(b.v[j+3],double(u[4*j+12]),s);
       }
       double d=(p+q)+(r+s);
       for(;j<(int)b.v.size();j++)d+=b.v[j]*u[4*j];''')
p.write_text(a)
p=Path('experiment.cpp')
a=(d/'exp_v2.cpp').read_text().replace(' template<int P>\n void packBlock',''' int refine=0; int budget=0; float threshold;
 __attribute__((noinline)) void fix(Byte*line,int col,int y) {
   if(budget<=0)return;
   budget--;
   double e;
   double value=dual->eval(col/4,y,col%4,e,refine==2);
   line[col]=Byte(std::clamp(value+.5,0.,255.));
 }
 template<int P,bool check>
 void packBlock''').replace('int ds,int x,int k){','int ds,int x,int k,int y){')
a=a.replace('   #pragma clang loop unroll(full)\n   for(int a=0;a<P;a++){\n     uint16x4_t', '''   F maxd=vdupq_n_f32(0.f);
   #pragma clang loop unroll(full)
   for(int a=0;a<P;a++){
     if(check)for(int i=0;i<4;i++)maxd=vmaxq_f32(maxd,vabdq_f32(vrndnq_f32(v[a][i]),v[a][i]));
     uint16x4_t''')
a=a.replace('   }\n }\n template<int P>\n void packMany', '''   }
   if(check&&vmaxvq_f32(maxd)>=threshold){
     for(int a=0;a<P;a++)for(int i=0;i<4;i++){
       auto d=vabdq_f32(vrndnq_f32(v[a][i]),v[a][i]);
       if(vmaxvq_f32(d)>=threshold)for(int j=0;j<4;j++)if(d[j]>=threshold)fix(out+ds*a,x+4*i+j,y+a);
     }
   }
 }
 template<int P,bool check=false>
 void packMany''')
a=a.replace('packBlock<P>(a,pitch,b,ds,x,k)','packBlock<P,check>(a,pitch,b,ds,x,k,y)').replace('packBlock<1>(a,pitch,b,ds,x,k)','packBlock<1,check>(a,pitch,b,ds,x,k,y)')
a=a.replace('       b[j*ds+x]=Byte(std::clamp(v+128.5f,0.f,255.f));','''       b[j*ds+x]=Byte(std::clamp(v+128.5f,0.f,255.f));
       if(check&&std::abs(std::round(v)-v)>=threshold)fix(b+j*ds,x,y+j);''')
a=a.replace('   if(mode&128)packMany<4>(dst,ds);','''   if(mode&1024){
    refine=(mode&512)?2:1; threshold=.5f-((mode&2048)?.000020f:.000045f);
    budget=w*h/1024+80;
    packMany<4,true>(dst,ds);
   }else if(mode&128)packMany<4>(dst,ds);''')
p.write_text(a)
