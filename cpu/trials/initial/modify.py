import sys
from pathlib import Path
d=Path(sys.argv[1])
p=Path("spline.h")
s=(d/'spline_a.h').read_text().replace('solve(){','solve(int phase=0){').replace('int u=(i-m)*4+x;','int u=(i-m)*4+x-phase;')
s=s.replace(' public:\n Axis bx,by;', (d/'sparse').read_text()+' Axis bx,by;')
s=s.replace('auto a=solve();','for(int z=0;z<4;z++)initRule(z);\nfor(int i=0;i<w;i++)xx.push_back(fold(i,nx));\nfor(int i=0;i<h;i++)yy.push_back(fold(i,ny));\nauto&a=masks[0].tap;')
p.write_text(s)
p=Path("experiment.cpp")
s=(d/'exp_a.cpp').read_text().replace(' void finalize', (d/'finish').read_text()+' void finalize')
s=s.replace('if(edge){if(mode&4)','if(edge){if(mode&64){if(mode&32)sparse(*coarse,src,ss);else sparse(*dual,src,ss);}else if(mode&4)')
p.write_text(s)
