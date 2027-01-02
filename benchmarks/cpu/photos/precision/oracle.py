"""Independent full-frame double-precision Gaussian via zero-padded spectral products."""

from functools import lru_cache

from policy import SIGMAS
from run import cv, np


@lru_cache(maxsize=16)
def spectrum(length, sigma):
    """One zero-phase circular response in OpenCV's packed real FFT layout."""
    r = 5 * sigma
    n = cv.getOptimalDFTSize(length + 2 * r)
    k = np.arange(-r, r + 1)
    taps = np.exp(-0.5 * (k / sigma) ** 2)
    kernel = np.zeros((1, n), np.float64)
    kernel[0, k] = taps / taps.sum()
    return cv.dft(kernel, flags=cv.DFT_ROWS)


def convolve(rows, sigma):
    """Only the retained samples have a full radius of replicated padding."""
    count, length = rows.shape
    weights = spectrum(length, sigma)
    n = weights.shape[1]
    out = np.empty_like(rows, dtype=np.float64, order="C")
    # Work in small contiguous batches to bound temporary memory.
    block = 96
    multiplier = np.repeat(weights, block, axis=0)
    for i in range(0, count, block):
        part = rows[i : i + block]
        a = cv.copyMakeBorder(
            np.ascontiguousarray(part, dtype=np.float64),
            0,
            0,
            5 * sigma,
            n - length - 5 * sigma,
            cv.BORDER_REPLICATE,
        )
        cv.dft(a, dst=a, flags=cv.DFT_ROWS)
        cv.mulSpectrums(a, multiplier[: len(part)], cv.DFT_ROWS, c=a)
        cv.dft(a, dst=a, flags=cv.DFT_ROWS | cv.DFT_INVERSE | cv.DFT_SCALE)
        out[i : i + block] = a[:, 5 * sigma : 5 * sigma + length]
    return out


def oracle(bgr, sigma):
    h, w, channels = bgr.shape
    y = convolve(bgr.reshape(h, -1).T, sigma)
    x = convolve(y.reshape(w, channels, h).reshape(w, -1).T, sigma)
    return x.reshape(channels, h, w).transpose(1, 2, 0).copy()


if __name__ == "__main__":
    from run import reference

    image = np.random.default_rng(19).integers(256, size=(57, 103, 3), dtype=np.uint8)
    for s in SIGMAS:
        expected = reference(image, np.arange(103), np.arange(57), s)
        np.testing.assert_allclose(oracle(image, s), expected, rtol=0, atol=1e-9)
    print("All five full-frame oracles match direct FP64 convolution.")
