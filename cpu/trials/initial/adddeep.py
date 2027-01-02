from pathlib import Path
import sys
d=Path(sys.argv[1])
a=(d/'spline_compact.h').read_text()
a=a.replace('std::array<Rule,8> masks8{};', '''std::array<Rule,16> masks8{};
#ifdef DEEP
    int spacing;
    int nx_mid=0,ny_mid=0,px_mid=0,py_mid=0;
    std::vector<float> mid;
#else
    static constexpr int spacing=8;
#endif''')
a=a.replace("masks8[i%8]","masks8[i%spacing]").replace("3+i/8","3+i/spacing")
a=a.replace('    nx8=(w+6)/8+7;ny8=(h+6)/8+7;', '''#ifdef DEEP
    spacing=(sigma>=64&&N==6)?16:8;
    if(spacing==16){
       nx_mid=(w+6)/8+7;ny_mid=(h+6)/8+7;px_mid=pitch(nx_mid);py_mid=pitch(ny_mid);
       mid.resize(4*px_mid*py_mid);
    }
#endif
    nx8=(w+spacing-2)/spacing+7;ny8=(h+spacing-2)/spacing+7;''')
a=a.replace('    int m=(5*sigma+7)/8+1,len=2*m+1;', '''#ifdef DEEP
    if(spacing==16){
       auto previous=t;t.assign(91,0);
       for(int i=0;i<43;i++)for(int j=0;j<=6;j++)t[i+8*j]+=previous[i]*wt[j];
    }
#endif
    const int radius=3*(spacing-1);
    int m=(5*sigma+spacing-1)/spacing+1,len=2*m+1;''')
a=a.replace('std::array<std::vector<float>,2> z','std::array<std::vector<float>,4> z').replace('phase<8;phase++','phase<spacing;phase++').replace('p+8*(i-j)<=42','p+spacing*(i-j)<=2*radius').replace('t[p+8*(i-j)]','t[p+spacing*(i-j)]').replace('p<=42;p++','p<=2*radius;p++').replace('x=(i-m)*8+p-21-phase','x=(i-m)*spacing+p-radius-phase')
a=a.replace('if(variance)for(int phase:{0,4})','if(variance)for(int phase=0;phase<spacing;phase+=4)').replace('N*(64.-1)','N*(spacing*spacing-1.)').replace('(i-m)*8-phase','(i-m)*spacing-phase')
a=a.replace('std::floor(offset/8.)','std::floor(double(offset)/spacing)').replace('offset-8*x','offset-spacing*x')
a=a.replace('   pass(buffer.data(),tmp,nx,nx8,py,tp);','''#ifdef DEEP
   if(spacing==16){
      pass(buffer.data(),tmp,nx,nx_mid,py,px_mid);
      pass(tmp,mid.data(),ny,ny_mid,px_mid,py_mid);
      pass(mid.data(),tmp,nx_mid,nx8,py_mid,tp);
   }else
#endif
   pass(buffer.data(),tmp,nx,nx8,py,tp);''')
a=a.replace('init8(kx,ky);temp.resize(4*py*px8);','''init8(kx,ky);
#ifdef DEEP
    temp.resize(4*py*std::max(px_mid,px8));
#else
    temp.resize(4*py*px8);
#endif''')
Path('spline.h').write_text(a)
p=Path('build.sh')
a=p.read_text().replace('clang++ "${opts[@]}"','if [[ "${DEEP:-0}" == 1 ]]; then opts+=(-DDEEP); fi\nclang++ "${opts[@]}"')
p.write_text(a)
