from shared import *
lib=ct.CDLL('./hb.so')
check=bind(lib,'verify',I,V,I,I)
for i in range(330):
 a=cv.cvtColor(cv.imread(f'data/{i}.jpg'),cv.COLOR_BGR2BGRA)
 assert check(a.ctypes.data,W,H)==1,i
s='330/330 photos bit-exact BGRA8, sigma=64 stride=32 dense fit, 1344x864'
Path('hbcheck.txt').write_text(s+'\n')
status(s)
