import os
for key in ['OPENBLAS_NUM_THREADS','VIPS_CONCURRENCY','OMP_NUM_THREADS','VECLIB_MAXIMUM_THREADS','MAGICK_THREAD_LIMIT']:os.environ[key]='1'
os.environ['OPENCV_OPENCL_RUNTIME']='disabled'
os.environ["MAGICK_OCL_DEVICE"]="OFF"
import numpy as np, time, ctypes as C, json, statistics as st, math, sys
from pathlib import Path
V,I,D,S=C.c_void_p,C.c_int,C.c_double,C.c_char_p
def bind(lib,name,restype,*args):
 f=getattr(lib,name);f.argtypes=args;f.restype=restype;return f
lib=C.CDLL('./bench.so' if sys.platform.startswith('linux') else './bench.dylib')
create=bind(lib,'create',V,I,I)
destroy=bind(lib,'destroy',None,V)
hb=bind(lib,'hb',None,V,V,V,I)
ref=bind(lib,'ref',None,I,I,V,V)
def sample(n):return sorted(set(range(0,n,31))|{n-1})
