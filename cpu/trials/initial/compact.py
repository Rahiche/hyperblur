from pathlib import Path
import sys
d=Path(sys.argv[1])
p=Path('spline.h')
a=(d/'spline_timed.h').read_text()
s=a.index(' struct Folded')
e=a.index(' void initRule',s)
a=a[:s]+'''#ifdef INDEXED
'''+a[s:e]+'''#else
 // Fold only when a particular output channel actually requests high
 // precision. Two small fixed packets replace O((width+height)*sigma)
 // precomputed doubles. Same coefficient order as the indexed version.
 struct Folded{int first,n;double error; double v[243];};
 void fold(Folded& u,int i,int n,bool wide){
    const auto&a=wide?masks8[i%8]:masks[i%4];
    int f=(wide?3+i/8:guard+i/4)-a.center,e=f+int(a.tap.size())-1;
    auto bound=[n](int t){return std::clamp(t,0,n-1);};
    u.first=bound(f);u.n=bound(e)-u.first+1;u.error=a.error;
    std::fill_n(u.v,u.n,0.);
    for(int j=f;j<=e;j++)u.v[bound(j)-u.first]+=a.tap[j-f];
 }
#endif
'''+a[e:]
a=a.replace('    auto &a=wide?xx8[x]:xx[x],&b=wide?yy8[y]:yy[y];','''#ifdef INDEXED
    auto &a=wide?xx8[x]:xx[x],&b=wide?yy8[y]:yy[y];
    int na=a.v.size(),nb=b.v.size();
#else
    Folded a,b;
    fold(a,x,wide?nx8:nx,wide);fold(b,y,wide?ny8:ny,wide);
    int na=a.n,nb=b.n;
#endif''')
a=a.replace('(int)b.v.size()', 'nb').replace('(int)a.v.size()', 'na')
a=a.replace('    for(int i=0;i<w;i++)xx8', '#ifdef INDEXED\n    for(int i=0;i<w;i++)xx8').replace('    if(variance)for(int phase', '#endif\n    if(variance)for(int phase')
a=a.replace('for(int i=0;i<w;i++)xx.push', '#ifdef INDEXED\nfor(int i=0;i<w;i++)xx.push').replace('auto&a=masks[0].tap;', '#endif\nauto&a=masks[0].tap;')
p.write_text(a)
p=Path('build.sh')
a=(d/'build_timed.sh').read_text().replace('clang++ -I"$out"', '''opts=()
if [[ "${INDEXED:-0}" == 1 ]]; then opts+=(-DINDEXED); else opts+=(-UINDEXED); fi
clang++ "${opts[@]}" -I"$out"''')
p.write_text(a)
