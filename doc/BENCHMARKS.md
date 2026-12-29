# Cross-Platform Hardware Benchmarks

Every number below was measured directly on isolated hardware GPUs across **four silicon vendors** (Apple, NVIDIA, Qualcomm, ARM) and **three graphics APIs** (CUDA 12, Metal, OpenGL ES 3.2). Raw benchmark logs and source code are included in [`benchmarks/`](../benchmarks/).

---

## 4K UHD (`3840 × 2160`, $\sigma = 64$) — All GPUs Side-by-Side

| Device & GPU | API | Raw `memcpy` | Reference (`SepG` / `MPS`) | Dual Kawase | Smol Gaussian | `HyperBlur-Exact` (ZC) | `T-BN-RC4` (Temporal ZC) | `BN-RC4` (Static ZC) | Best Speedup |
|---|---|---:|---:|---:|---:|---:|---:|---:|---|
| **NVIDIA L4 24 GB** *(Google Cloud)* | CUDA 12 | 0.2673 ms | 8.7849 ms *(SepG)* | 0.5100 ms *(41.39 dB)* | 0.4086 ms *(50.46 dB)* | **0.0338 ms** *(55.44 dB)* | **0.0113 ms** *(40.34 dB)* | **0.0113 ms** *(T-RC8: 0.0123 ms)* | **780×** SepG · **45.1×** Kawase · **23.7×** `memcpy` |
| **Apple M3** *(Desktop Unified)* | Metal 4 | 0.8416 ms | 1.2714 ms *(MPS)* | 2.0142 ms | 1.2561 ms | **0.3926 ms** *(54.01 dB)* | **0.0660 ms** *(49.11 dB)* | **0.0379 ms** *(47.15 dB)* | **33.5×** MPS · **53.1×** Kawase · **22.2×** `memcpy` |
| **iPhone 16 Pro** *(Apple A18 Pro)* | Metal | 1.4684 ms | 1.6806 ms *(MPS)* | 2.5626 ms | 1.8227 ms | **0.6184 ms** | **0.0695 ms** | **0.0373 ms** | **45.0×** MPS · **68.7×** Kawase · **39.4×** `memcpy` |
| **iPhone SE 3** *(Apple A15)* | Metal | 2.6890 ms | 6.3100 ms *(MPS)* | 10.7624 ms | 7.8576 ms | **1.1346 ms** | **0.1901 ms** | **0.1575 ms** | **40.1×** MPS · **68.3×** Kawase · **17.1×** `memcpy` |
| **Samsung Galaxy S24** *(Adreno 750)* | GLES 3.2 | 0.8421 ms | 40.2857 ms *(SepG)* | 2.1320 ms | 1.8340 ms | **0.6488 ms** | **0.5106 ms** *(live: 0.022–0.050 ms)* | **0.4185 ms** | **96.3×** SepG · **5.09×** Kawase · **2.01×** `memcpy` |
| **Google Pixel 9 Pro** *(Mali-G715)* | GLES 3.2 | 2.7872 ms | 126.4583 ms *(SepG)* | 6.5353 ms | 4.8124 ms | **2.5426 ms** | **0.8587 ms** *(live: 0.114–0.226 ms)* | **0.8433 ms** | **150.0×** SepG · **7.75×** Kawase · **3.31×** `memcpy` |

### Highlights

* **5K Studio (`5120 × 2880`, $\sigma = 64$) on NVIDIA L4:** `T-BN-RC4 (ZC)` finishes in **`0.0133 ms`** (**1,172×** vs. SepG, **73.4×** vs. Dual Kawase, **37.3×** faster than raw `memcpy`), and `Exact (ZC)` reaches **`55.91 dB`** in `0.2888 ms` (**1.72×** faster than `memcpy`).
* **Full-Output Texture Mode:** Even when forced to write a full 4K `RGBA8` output texture, `BN-RC4 (Full Out)` beats raw 4K `memcpy` on both Apple M3 (`0.4984 ms` vs. `0.8416 ms`, **1.69×**) and NVIDIA L4 (`0.2376 ms` vs. `0.2673 ms`, **1.12×**).
* **Real-Device 120 FPS:** Live Firebase Test Lab device recordings sustained locked **119.1–120.4 FPS** Liquid Glass compositing on both Galaxy S24 and Pixel 9 Pro (`268 mW` GPU rail power on Pixel 9 Pro).

---

## Visual Quality Comparison

### 4K Gaussian Fidelity ($\sigma = 64$)
![4K Visual Comparison at sigma=64](assets/visual_sigma64_comparison.png)

### 12× Amplified Error Heatmaps ($\sigma = 32$)
![12x Amplified Spatial Error Heatmaps at sigma=32](assets/visual_sigma32_error_heatmaps.png)

### 4× Zoomed Small Radius ($\sigma = 3$): Dual Kawase vs. HyperBlur Banded MMA
![4x Zoomed Small-Radius sigma=3 Comparison](assets/visual_sigma3_matrix_zoom.png)

---

## Raw Telemetry & Videos

* **Showcase & Device Recordings:** Download 4K 60 FPS showcase videos and real-device Firebase Test Lab recordings from the [GitHub Release (`v0.1.0`)](https://github.com/Rahiche/hyperblur/releases/tag/v0.1.0).
* **Raw GPU Logs:**
  * [`nvidia_l4_cuda.txt`](../benchmarks/results/nvidia_l4_cuda.txt)
  * [`ios_iphone16pro_a18pro.txt`](../benchmarks/results/ios_iphone16pro_a18pro.txt)
  * [`ios_iphonese3_a15.txt`](../benchmarks/results/ios_iphonese3_a15.txt)
  * [`android_galaxy_s24_adreno750.txt`](../benchmarks/results/android_galaxy_s24_adreno750.txt)
  * [`android_pixel9pro_mali_g715.txt`](../benchmarks/results/android_pixel9pro_mali_g715.txt)
* **Full Results:** [`RESULTS.md`](../RESULTS.md)
