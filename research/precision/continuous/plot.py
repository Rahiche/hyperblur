"""python3 -B plot.py /path/to/HyperBlur/benchmarks/scale"""
import csv
import check_counts as C
C.c=4
a,b=[i*i*C.Q//(1024*10**8)-C.Q//4 for i in C.gaps[2][1:3]]
assert C.lower(a,b,4)
_,v,f,line,mask=C.witness(a,b)
def response(q):
 return (f(C.bracket(q)[0])-line(q)/(b-a))/C.U
def X(q):return 365+(q-a)*444/(b-a)
def Y(y):return 119-y*32
out=['''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 864 336" role="img">
<title>One extra level is necessary between widths 60.36 and 75.70</title>
<desc>Binary concentric pattern on the left. On the right its response falls 4.30 codes below the affine witness line.</desc>
<rect width="864" height="336" rx="14" fill="#f1f4f7"/>
<g font-family="Helvetica Neue,Arial,sans-serif" fill="#163047">
<text x="24" y="33" font-size="17" font-weight="bold">A binary input</text>
<text x="294" y="33" font-size="17" font-weight="bold">Response minus the witness line · codes</text>''']
for y in range(-11,12):
 for x in range(-11,12):
  color='#ffffff' if abs(x)*12+abs(y) in mask else '#10334b'
  out.append(f'<rect x="{24+10*(x+11)}" y="{55+10*(y+11)}" width="10" height="10" fill="{color}"/>')
out.append('''<rect x="24" y="55" width="230" height="230" stroke="#c8d3da" fill="none"/>
<text x="24" y="314" font-size="14">23 × 23 · white = 255</text>''')
for val in [0,-2,-4]:
 c='#a44828' if val==-4 else '#a9b8c5'
 y=Y(val)
 out.append(f'<path d="M342 {y}H833" stroke="{c}" stroke-dasharray="5 4"/><text x="324" y="{y+5}" text-anchor="end" font-size="15">{val}</text>')
for q in (a,b):
 x=X(q)
 out.append(f'<path d="M{x} 65V283" stroke="#99a9b6" stroke-dasharray="3 4"/><text x="{x}" y="306" font-size="14" text-anchor="middle">{q/C.Q:.3f}</text>')
pts=[]
with open('witness.csv','w') as fl:
 w=csv.writer(fl); w.writerow(['variance','response_minus_line_codes'])
 for i in range(-10,211):
  q=a+(b-a)*i//200
  val=response(q);pts.append(f'{X(q):.2f},{Y(val):.2f}')
  w.writerow([q/C.Q,val])
out.append(f'<polyline points="{" ".join(pts)}" fill="none" stroke="#007567" stroke-width="3.5"/><circle cx="{X(v):.2f}" cy="{Y(response(v)):.2f}" r="5" fill="#a44828"/>')
out.append('''<path d="M365 81 V71 H809 V81" fill="none" stroke="#143247"/>
<text x="587" y="61" font-size="14" text-anchor="middle">At least one interior knot</text>
<text x="587" y="306" font-size="14" text-anchor="middle">Variance on the reduced grid</text>
<text x="530" y="279" font-size="14" fill="#913b1d" font-weight="bold">−4.30</text>
</g></svg>''')
open('witness.svg','w').write('\n'.join(out))
print(response(v))
