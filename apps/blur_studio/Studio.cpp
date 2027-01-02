extern "C" {
#include "Studio.h"
}
#include <algorithm>
#include <string>
#include <dlfcn.h>

struct Kernel {
    void *(*make)(int, int, int, int);
    void (*apply)(void *, const uint8_t *, int, uint8_t *, int, double *);
    void (*release)(void *);
    void (*counts)(void *, int *);
} kernels[3];
static void *(*fft)(int, int, int, int, int);
static void (*filter)(void *, const uint8_t *, uint8_t *);
static void (*destroy)(void *);
static int (*standard)(int, int, double, const uint8_t *, size_t, uint8_t *, size_t);

int loadKernels(const char *dir) {
    auto load = [&](const char *file) {
        return dlopen((std::string(dir) + "/" + file).c_str(), RTLD_NOW | RTLD_LOCAL | RTLD_FIRST);
    };
    for (int i = 0; i < 3; ++i) {
        auto lib = load(i == 0 ? "accuracy.dylib" : i == 1 ? "speed.dylib" : "previous.dylib");
        if (!lib) return 0;
        auto &k = kernels[i];
        k.make = (decltype(k.make))dlsym(lib, "build");
        k.apply = (decltype(k.apply))dlsym(lib, "run");
        k.release = (decltype(k.release))dlsym(lib, "release");
        k.counts = (decltype(k.counts))dlsym(lib, "counters");
        if (!i) standard = (decltype(standard))dlsym(lib, "hyperblur_rgba8");
        if (!k.make || !k.apply || !k.release || !k.counts || !standard) return 0;
    }
    auto lib = load("fft.dylib");
    if (!lib) return 0;
    fft = (decltype(fft))dlsym(lib, "make");
    filter = (decltype(filter))dlsym(lib, "run_filter");
    destroy = (decltype(destroy))dlsym(lib, "destroy");
    return fft && filter && destroy;
}

int blur(const uint8_t *src, uint8_t *dst, int w, int h, int sigma, int mode) {
    if (!src || !dst || w < 2 || h < 2 || sigma < 32 || sigma > 96 || sigma % 16) return -1;
    try {
        if (mode == 2) return standard(w, h, sigma, src, 4*w, dst, 4*w) ? -1 : 0;
        if (mode == 0 || mode == 1 || mode == 4) {
            auto &k = kernels[mode == 4 ? 2 : mode];
            void *p = k.make(w, h, sigma, mode == 0 ? 55 : mode == 1 ? 22 : 13);
            if (!p) return -1;
            k.apply(p, src, 4*w, dst, 4*w, nullptr);
            int s[5] = {};
            k.counts(p, s);
            k.release(p);
            if (mode == 1 || (mode == 0 && s[4] >= 0) || (mode == 4 && !s[4] && s[0] < w*h/8192 + 30 && s[1] < w*h/2048 + 120))
                return 0;
        }
        auto *p = fft(w, h, sigma, 61, 11);
        if (!p) return -1;
        filter(p, src, dst);
        destroy(p);
        return mode == 3 ? 0 : 1;
    } catch (...) { return -1; }
}

int compareRGB(const uint8_t *a, const uint8_t *b, uint8_t *map, int w, int h, int *peak) {
    int count = 0, hi = 0;
    // Preserve the exact spatial distribution on dense error maps. Enlarge
    // only sparse marks, with larger errors taking precedence on overlap.
    constexpr uint32_t dark = 0xff161311u, yellow = 0xff52cbffu, red = 0xff655affu;
    auto *pixels = reinterpret_cast<uint32_t *>(map);
    struct Mark { int index; uint32_t color; } sparse[512];
    for (int i = 0; i < w*h; ++i) {
        int e = 0;
        for (int c = 0; c < 3; ++c) e = std::max(e, std::abs(a[i*4+c]-b[i*4+c]));
        pixels[i] = e == 0 ? dark : e == 1 ? yellow : red;
        if (!e) continue;
        if (count < 512) sparse[count] = {i, pixels[i]};
        ++count;
        hi = std::max(e, hi);
    }
    const int radius = std::clamp(std::max(w,h)/220, 3, 6);
    if (count <= 512) for (int n = 0; n < count; ++n) {
        int i = sparse[n].index, x = i % w, y = i / w;
        uint32_t color = sparse[n].color;
        for (int j = std::max(0, y-radius); j <= std::min(h-1,y+radius); ++j)
            for (int k = std::max(0, x-radius); k <= std::min(w-1,x+radius); ++k)
                if (pixels[j*w+k] != red) pixels[j*w+k] = color;
    }
    *peak = hi;
    return count;
}
