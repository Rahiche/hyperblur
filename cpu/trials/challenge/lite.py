import sys
from pathlib import Path
a=Path(sys.argv[1])
p=(a/'new.cpp').read_text()
p=p.replace('        line[col] = Byte', '''        if((mode&SOURCE)&&srcBudget>0&& std::abs(value-std::floor(value)-.5)< ((mode&STRICT)?.000010:.000005)){
            srcBudget--;directCount++;
            value=sourcePoint(col/4,y,col%4);
        }
        line[col] = Byte''')
p=p.replace('        edgeQueries = edgeDirect = 0;', '''        image=src;srcStride=ss;srcBudget=w*h/32768+8;directCount=0;
        edgeQueries = edgeDirect = 0;''').replace('        p[1] = edgeDirect;','        p[1] = (mode&SOURCE)?directCount:edgeDirect;')
p=p.replace('        stream | vectorEdge,','''        pre|both|bare|(1<<22),pre|both|bare|(1<<22)|(1<<24),
        pre|bare|(1<<22),pre|projY|bare|(1<<22),
        light|gate|bare|quick|pair|(1<<22),
        stream | vectorEdge,''').replace('id >= 10','id >= 15')
p=p.replace(': q(W, H, sigma),', ': q(W, H, sigma,flags&QUICK),').replace('        init();','        if(!(flags&QUICK))init();')
p=p.replace('n, mode & 16384);','n, mode & 16384,mode&QUICK);')
(a/'new.cpp').write_text(p)
p=(a/'new.h').read_text().replace('bool simple = false)','bool simple = false, bool lean=false)').replace('        for (int z = 0; z < 4; z++)\n            initRule(z);','        if(!lean||S==16)for (int z = 0; z < 4; z++)initRule(z);')
p=p.replace('        if (variance) {\n            auto y = a;', '        if (lean&&S>16)return;\n        if (variance) {\n            auto y = a;')
(a/'new.h').write_text(p)
