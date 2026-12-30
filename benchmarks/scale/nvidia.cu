#include "gpu.hpp"
#include <cuda_fp16.h>
#include <cuda_runtime.h>
using namespace study;
#define CHECK(expr)                                                            \
  do {                                                                         \
    cudaError_t rc = (expr);                                                   \
    if (rc != cudaSuccess) {                                                   \
      fprintf(stderr, "line %d: %s\n", __LINE__, cudaGetErrorString(rc));      \
      exit(1);                                                                 \
    }                                                                          \
  } while (0)

struct Volume {
  cudaArray_t mem = nullptr;
  cudaTextureObject_t tex = 0;
  cudaSurfaceObject_t surf = 0;
  void create(int w, int h, int z = 0) {
    cudaChannelFormatDesc format =
        z ? cudaCreateChannelDesc(16, 16, 16, 16, cudaChannelFormatKindFloat)
          : cudaCreateChannelDesc<uchar4>();
    if (z)
      CHECK(cudaMalloc3DArray(&mem, &format, make_cudaExtent(w, h, z),
                              cudaArraySurfaceLoadStore));
    else
      CHECK(cudaMallocArray(&mem, &format, w, h, cudaArraySurfaceLoadStore));
    cudaResourceDesc resource{};
    resource.resType = cudaResourceTypeArray;
    resource.res.array.array = mem;
    cudaTextureDesc d{};
    d.addressMode[0] = d.addressMode[1] = d.addressMode[2] =
        cudaAddressModeClamp;
    d.filterMode = cudaFilterModeLinear;
    d.normalizedCoords = 1;
    d.readMode = z ? cudaReadModeElementType : cudaReadModeNormalizedFloat;
    CHECK(cudaCreateTextureObject(&tex, &resource, &d, nullptr));
    CHECK(cudaCreateSurfaceObject(&surf, &resource));
  }
  ~Volume() {
    if (tex)
      cudaDestroyTextureObject(tex);
    if (surf)
      cudaDestroySurfaceObject(surf);
    if (mem)
      cudaFreeArray(mem);
  }
};
__constant__ int netF[16] = {0,  11, 14, 5, 7,  12, 9, 2,
                             13, 6,  3,  8, 10, 1,  4, 15};
__constant__ int netA[16] = {0, 11, 7, 12, 9, 2, 14, 5,
                             1, 10, 6, 13, 8, 3, 15, 4};
__device__ void add(float4 &a, float4 b, float t) {
  a.x += b.x * t;
  a.y += b.y * t;
  a.z += b.z * t;
  a.w += b.w * t;
}
__device__ ushort4 pack(float4 c) {
  return make_ushort4(
      __half_as_ushort(__float2half(c.x)), __half_as_ushort(__float2half(c.y)),
      __half_as_ushort(__float2half(c.z)), __half_as_ushort(__float2half(c.w)));
}
template <bool Dense>
__global__ void reduce(cudaTextureObject_t src, cudaSurfaceObject_t grid) {
  int id = (blockIdx.x * blockDim.x + threadIdx.x) / (Dense ? 32 : 1),
      x = id % X, y = id / X;
  if (y >= Y)
    return;
  int lane = threadIdx.x % 32;
  float4 a = make_float4(0, 0, 0, 0);
  int phase = ((x + 2) % 4) * 4 + (y + 2) % 4;
#pragma unroll
  for (int k = 0; k < (Dense ? 8 : 16); k++) {
    int i = Dense ? 2 * (lane / 4) + k / 4 : k;
    int j = Dense ? 4 * (lane % 4) + k % 4 : netF[i] ^ netA[phase];
    float u = ((x - 2) * 32 + 2 * j + 1) * (1.f / W),
          v = ((y - 2) * 32 + 2 * i + 1) * (1.f / H);
    add(a, tex2D<float4>(src, u, v), Dense ? 1.f / 256 : 1.f / 16);
  }
  if (Dense) {
    for (int m = 16; m; m >>= 1) {
      a.x += __shfl_down_sync(0xffffffff, a.x, m);
      a.y += __shfl_down_sync(0xffffffff, a.y, m);
      a.z += __shfl_down_sync(0xffffffff, a.z, m);
      a.w += __shfl_down_sync(0xffffffff, a.w, m);
    }
    if (lane)
      return;
  }
  surf3Dwrite(pack(a), grid, 8 * x, y, 0);
}
template <bool Vertical>
__global__ void blur(cudaTextureObject_t src, cudaSurfaceObject_t dst,
                     const Bank *b, int n) {
  int x = blockIdx.x * blockDim.x + threadIdx.x,
      y = blockIdx.y * blockDim.y + threadIdx.y, z = blockIdx.z;
  if (x >= X || y >= Y)
    return;
  float4 c = make_float4(0, 0, 0, 0);
#pragma unroll
  for (int i = 0; i < 12; i++) {
    float t = b->taps[z][i][0];
    add(c,
        tex3D<float4>(src, (x + .5f + (Vertical ? 0 : t)) * (1.f / X),
                      (y + .5f + (Vertical ? t : 0)) * (1.f / Y),
                      Vertical ? (z + .5f) / n : .5f),
        b->taps[z][i][1]);
  }
  surf3Dwrite(pack(c), dst, 8 * x, y, z);
}
__global__ void draw(cudaTextureObject_t src, uchar4 *out,
                     const unsigned char *scale, const Bank *b) {
  int x = blockIdx.x * blockDim.x + threadIdx.x,
      y = blockIdx.y * blockDim.y + threadIdx.y;
  if (x >= W || y >= H)
    return;
  int id = y * W + x;
  float4 c =
      tex3D<float4>(src, ((x + .5f) / 32 + 2) * (1.f / X),
                    ((y + .5f) / 32 + 2) * (1.f / Y), b->slice[scale[id]]);
  out[id] = make_uchar4(c.x * 255 + .5f, c.y * 255 + .5f, c.z * 255 + .5f,
                        c.w * 255 + .5f);
}

int main() {
  cudaDeviceProp device{};
  CHECK(cudaGetDeviceProperties(&device, 0));
  printf("device %s\n", device.name);
  Volume src[FRAMES], grid, mid[N], finals[N];
  Bank *coefficients;
  unsigned char *maps[FRAMES];
  uchar4 *pixels;
  CHECK(cudaMalloc(&pixels, W * H * 4));
  CHECK(cudaMalloc(&coefficients, sizeof(Bank) * N));
  grid.create(X, Y, 1);
  for (int i = 0; i < FRAMES; i++) {
    Input a(i);
    src[i].create(W, H);
    CHECK(cudaMemcpy2DToArray(src[i].mem, 0, 0, a.rgba.data(), W * 4, W * 4, H,
                              cudaMemcpyHostToDevice));
    CHECK(cudaMalloc(&maps[i], W * H));
    CHECK(cudaMemcpy(maps[i], a.scale.data(), W * H, cudaMemcpyHostToDevice));
  }
  for (int i = 0; i < N; i++) {
    Bank b(definitions[i]);
    CHECK(
        cudaMemcpy(coefficients + i, &b, sizeof(Bank), cudaMemcpyHostToDevice));
    mid[i].create(X, Y, definitions[i].n);
    finals[i].create(X, Y, definitions[i].n);
  }
  auto launch = [&](Task t, int p) {
    int i = t.index, n = definitions[i].n;
    if (t.stage) {
      if (t.dense)
        reduce<true><<<(X * Y + 3) / 4, 128>>>(src[p].tex, grid.surf);
      else
        reduce<false><<<(X * Y + 127) / 128, 128>>>(src[p].tex, grid.surf);
    }
    dim3 threads(32, 4), blocks((X + 31) / 32, (Y + 3) / 4, n);
    blur<false>
        <<<blocks, threads>>>(grid.tex, mid[i].surf, coefficients + i, n);
    blur<true>
        <<<blocks, threads>>>(mid[i].tex, finals[i].surf, coefficients + i, n);
    if (t.stage == 2)
      draw<<<dim3((W + 31) / 32, (H + 3) / 4), threads>>>(
          finals[i].tex, pixels, maps[p], coefficients + i);
  };
  std::vector<__half> coarse(X * Y * 4);
  std::vector<unsigned char> dest(W * H * 4);
  for (int d = 0; d < 2; ++d)
    for (int p = 0; p < FRAMES; p++) {
      launch({0, d, 2}, p);
      CHECK(cudaGetLastError());
      cudaMemcpy3DParms copy{};
      copy.srcArray = grid.mem;
      copy.dstPtr = make_cudaPitchedPtr(coarse.data(), 8 * X, X, Y);
      copy.extent = make_cudaExtent(X, Y, 1);
      copy.kind = cudaMemcpyDeviceToHost;
      CHECK(cudaMemcpy3D(&copy));
      Field f;
      for (int k = 0; k < X * Y; k++)
        for (int c = 0; c < 3; c++)
          f[k][c] = 255. * __half2float(coarse[k * 4 + c]);
      Probe probe(f, p);
      for (int i = 0; i < N; i++) {
        launch({i, d, 2}, p);
        CHECK(cudaGetLastError());
        CHECK(
            cudaMemcpy(dest.data(), pixels, W * H * 4, cudaMemcpyDeviceToHost));
        probe.compare(definitions[i].name, d, p, dest.data());
      }
      fflush(stdout);
    }
  cudaEvent_t start, end;
  CHECK(cudaEventCreate(&start));
  CHECK(cudaEventCreate(&end));
  for (int r = -2; r < ROUNDS; r++) {
    for (auto task : schedule(r)) {
      CHECK(cudaEventRecord(start));
      for (int j = 0; j < BATCH; j++)
        launch(task, (r + FRAMES + j) % FRAMES);
      CHECK(cudaEventRecord(end));
      CHECK(cudaEventSynchronize(end));
      float ms;
      CHECK(cudaEventElapsedTime(&ms, start, end));
      if (r >= 0)
        printf("T,%s,%d,%d,%d,%.9f\n", definitions[task.index].name, task.dense,
               task.stage, r, ms / BATCH);
    }
    fflush(stdout);
  }
  CHECK(cudaEventDestroy(start));
  CHECK(cudaEventDestroy(end));
  for (auto ptr : maps)
    CHECK(cudaFree(ptr));
  CHECK(cudaFree(pixels));
  CHECK(cudaFree(coefficients));
}
