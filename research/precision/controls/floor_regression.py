"""Exact counterexample and static guard for the five proof programs.
Run from any working directory using Python 3.10+ with assertions enabled.
"""
import ast
from fractions import Fraction
from math import floor
from pathlib import Path
assert __debug__
q = 2**57
r, c = 9, 4
x = Fraction(13,16)
taps = range(-r, r+1)
p = [x**(i*i)/(c*sum(x**(j*j) for j in taps if (j-i)%c == 0)) for i in taps]
assert sum(p)==1 and 2 < sum(z*i*i for z,i in zip(p,taps)) < Fraction(165,16)
lost = q - sum(floor(q*z) for z in p)
assert lost==13
distance_times_U = 255*(q*q - (q-lost)**2)
old = 255*(2*r+2)*q
new = 510*(2*r+1)*q
assert old < distance_times_U < new
print('Counterexample, old allowance exceeded by factor', distance_times_U/old)
# Inspect assignments without importing proof modules, which can recompute tables.
folder = Path(__file__).resolve().parents[1]/'continuous'
for name in ('check_counts','variants','relocate','rounding','dual'):
    tree = ast.parse((folder/(name+'.py')).read_text())
    values = [ast.dump(n.value) for n in ast.walk(tree) if isinstance(n, ast.Assign)
              and any(ast.unparse(t) in ('E','m.E') for t in n.targets)]
    required = {'check_counts':'510*23*Q','dual':'510*19*Q'}.get(name,'510*(2*r+1)*m.Q')
    assert values==[ast.dump(ast.parse(required,mode='eval').body)], (name,required)
print('All five proof programs use the corrected product allowance.')
