import sys
from pathlib import Path
a=Path(sys.argv[1])
p=(a/'new.cpp').read_text()
p=p.replace('if(mode&FIT)refit();','if(mode&FIT)refit();if(mode&PROGRESSIVE)retained.resize(q.rows.size());')
p=p.replace('                fx<16>(rows,py,aux.data(),q.px,projectX);','''                if(mode&PROGRESSIVE){q.rows.swap(retained);rows=retained.data();}
                if(mode&BALANCE)blocked(rows);else fx<16>(rows,py,aux.data(),q.px,projectX);''')
p=p.replace('mode&QUICK);','mode&QUICK,mode&AGAIN);')
p=p.replace('        if((mode&SOURCE)','''        if((mode&(PROGRESSIVE|AGAIN))&&srcBudget>0&& std::abs(value-std::floor(value)-.5)< ((mode&LIGHTER)?.000002:.000004)){
            srcBudget--;directCount++;
            if(mode&PROGRESSIVE)value=query(col/4,y,col%4,true);
            else value=dual->eval(col/4,y,col%4,e,s>=16,s>=16);
        }
        if((mode&SOURCE)''')
p=p.replace('p[1] = (mode&SOURCE)?directCount:edgeDirect;', 'p[1] = directCount+edgeDirect;')
start=p.index('        stream | vectorEdge,')
end=p.index('        return nullptr;',start)
p=p[:start]+'''        efficient,efficient|balance,efficient|balance|prog,efficient|balance|prog|lt,
        big|again,big|again|lt,
        big,big|again|lt|three,big|again|three};
    if (id < 0 || id >= int(sizeof(options)/sizeof(int)))
'''+p[end:]
p=p.replace('    const int options[]', '''    const int balance=1<<28,prog=1<<29,ag=1<<27,lt=1<<30;
    const int efficient=pre|both|bare|(1<<25)|(1<<26)|pair|center;
    const int big=light|gate|bare|quick|pair|center,again=s>=32?ag:0;
    const int options[]''')
(a/'new.cpp').write_text(p)
p=(a/'new.h').read_text()
p=p.replace('bool lean=false)','bool lean=false,bool again=false)').replace('if(!lean||S==16)','if(!lean||S==16||(again&&S<64))')
p=p.replace('    void init8(int kx, int ky) {','''    std::array<Rule,8> medium{};
    void init8(int kx, int ky,bool again) {''').replace('        init8(kx, ky);','        init8(kx, ky,again);')
i=p.index('        const int radius = 3 * (spacing')
j=p.index('#ifdef INDEXED',i)
sec=p[i:j]
p=p[:i]+'''        if(again&&spacing==16){
            // Reuse the fit routine at stride eight with the intermediate analysis filter.
            std::vector<int> previous(43);
            for(int j=0;j<=N;j++)for(int i=-R;i<=R;i++)previous[21+i+4*(j-N/2)]+=wt[j]*coeff(i);
            fitMasks(8,previous,medium);
        }
        int m=(5*sigma+spacing-1)/spacing+1, len=2*m+1;
        auto z=fitMasks(spacing,t,masks8);
'''+p[j:]
i=p.index('    void init8(int kx')
p=p[:i]+'''    template<class Rules>
    std::array<std::vector<float>,4> fitMasks(int spacing,const std::vector<int>&t,Rules&masks8){
'''+sec+'''        return z;
    }
'''+p[i:]
p=p.replace('void fold(Folded &u, int i, int n, bool wide) {','void fold(Folded &u, int i, int n, bool wide,bool finer) {\n        int spacing=finer?8:this->spacing;').replace('        const auto &a = wide ? masks8', '        const auto &a = finer?medium[i%8]:wide ? masks8')
p=p.replace('double &bound, bool wide = false)', 'double &bound, bool wide = false,bool finer=false)').replace('wide ? nx8 : nx, wide);','finer?nx_mid:wide ? nx8 : nx, wide,finer);').replace('wide ? ny8 : ny, wide);','finer?ny_mid:wide ? ny8 : ny, wide,finer);').replace('auto *f = wide ? coarser','auto *f = finer?mid.data():wide ? coarser').replace('int sp = wide ? py8', 'int sp = finer?py_mid:wide ? py8')
(a/'new.h').write_text(p)
