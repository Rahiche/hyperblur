#pragma once
#include <stdint.h>
int loadKernels(const char *dir);
int blur(const uint8_t *src, uint8_t *dst, int w, int h, int sigma, int mode);
int compareRGB(const uint8_t *a, const uint8_t *b, uint8_t *map, int w, int h, int *peak);
