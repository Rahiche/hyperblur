from cases import *
ids=['f97de5edf50282ebfb429a74deb142aba3c99d42918570e03386942a35510ed3','4927a3b360264950114b8034d869fd61cf1dc9c8f8bb889b3f30ec473b685725']
cv.setUseOptimized(False)
if hasattr(cv,'ipp'):cv.ipp.setUseIPP(False)
for k,name,expected in zip(photos,filenames,ids):
    y=encode(cv.resize(cv.imread(name,cv.IMREAD_COLOR),(W,H),interpolation=cv.INTER_CUBIC),95)
    print('Generated',k,len(y),digest(y),expected==digest(y))
    Path(k+'-4k-q95.jpg').write_bytes(y.tobytes())
