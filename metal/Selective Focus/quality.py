"""Assess the exported Metal results as RGB code values."""
from pathlib import Path
import numpy as np
from PIL import Image
folder = Path('Results/frames')
def read(name):
    with Image.open(name) as im:
        return np.array(im.convert('RGB'),dtype=np.int16)
print("width,n,method,mean_abs,p99_abs,max_abs,psnr_db")
for path in sorted(folder.glob('*-MPS.png')):
    width,n,_ = path.name.split('-')
    ref = read(path)
    for p in sorted(folder.glob(f'{width}-{n}-*.png')):
        if p == path: continue
        err = np.abs(ref - read(p))
        psnr = 10*np.log10(255**2/(np.mean(np.square(err,dtype=np.float32))))
        print(width,n,p.stem.split('-')[-1],f'{err.mean():.3f}',int(np.quantile(err,.99)),int(err.max()),f'{psnr:.2f}',sep=',')
