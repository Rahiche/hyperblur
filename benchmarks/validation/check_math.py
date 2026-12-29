"""Independent arithmetic checks. Standard library only. No GPU measurements."""
from math import ceil, cos, exp, floor, log10, pi, sin, sqrt

S = 32
sr = sqrt(4 - 5 / 12 + 1 / (12 * S**2))
R = ceil(3 * sr)
w = [exp(-0.5 * (i / sr)**2) for i in range(-R, R + 1)]
print(f"residual sigma {sr:.6f}, radius {R}")
for omega in [pi/2, pi]:
    ideal = exp(-0.5 * (sr * omega)**2) * (sin(omega/2)/(omega/2))**4
    residual = sum(x*cos((i - R)*omega) for i,x in enumerate(w)) / sum(w)
    # Evaluate cubic reconstruction at a coarse knot, [1,4,1]/6.
    knot = residual * (2 + cos(omega))/3
    print(f"omega/pi={omega/pi} ideal {20*log10(ideal):.3f} dB, discrete residual {20*log10(abs(residual)):.3f} dB, with spline at knot {20*log10(abs(knot)):.3f} dB")


def avg_sq(a, b):
    return (a*a + a*b + b*b)/3


rc4 = avg_sq(.265, .405)/2
rc8 = (avg_sq(.325, .420) + avg_sq(.128, .206))/4
for rc in (rc4, rc8):
    print(f"radius term {rc:.8f} S^2, deficit vs box incl. 1/6 tent term {100*((S*S-1)/12 - rc*S*S - 1/6)/64**2:.4f}%")

# Equation 7, repeated 1px vertical stripe at the first source column of
# every cell. Pixel centers are i + 0.5. No tap gets within tent support.
for max_r in (.405, .420):
    nearest = (.5 - max_r)*S - .5
    assert nearest > 1
    print(f"max radius {max_r} S, distance >= {nearest:.2f} from stripe, estimated 0 vs true mean {1/S:.5f}")
# IGN's two shifted arguments permit only two wrapped differences in real arithmetic.
def frac(x):
    return x - floor(x)


def ign(x, y):
    return frac(52.9829189*frac(.06711056*x+.00583715*y))


print('distinct wrapped IGN differences over 120 x 68 (rounded)', sorted({
    round(frac(ign(x+17,y+31)-ign(x,y)), 8) for x in range(120) for y in range(68)
}))
for sigma, scale in [(3.5,1), (8.5,4), (17,8), (34,16), (68,32), (136,64), (272,128), (512,256)]:
    r = sigma if scale == 1 else sqrt((sigma/scale)**2 - 5/12 + 1/(12*scale**2))
    print(f"sigma={sigma} scale={scale} residual={r:.6f}")
s = 3.5
print("13-tap retained 1D mass and effective sigma at sigma=3.5")
print(sum(exp(-.5*(i/s)**2) for i in range(-6,7))/sum(exp(-.5*(i/s)**2) for i in range(-100,101)),
      sqrt(sum(i*i*exp(-.5*(i/s)**2) for i in range(-6,7))/sum(exp(-.5*(i/s)**2) for i in range(-6,7))))
print("4K field KiB", [4*ceil(3840/s)*ceil(2160/s)/1024 for s in [1,16,32]])
print("Bubbles ping-pong KiB", [(240*135+120*68+60*34)*2*b/1024 for b in (4,8)])
print("Gallery p50 raster gains", [round(a/b,3) for a,b in [(9.17,5.13),(9.17,4.44),(1.81,1.71),(3.37,2.92)]])
print("L4 4K Exact implied cold read GB/s", 3840*2160*4/.0338/1e6)
print("Control full speedups vs MPS and RMSE factors relative to MPS", [(round(1.2065/t,3),round(10**((56.83-p)/20),3)) for t,p in [(.8062,55.31),(.5142,46.27),(.4829,41.78)]])
