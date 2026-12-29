// At S=32 sample 16 of the 256 disjoint 2x2 blocks. For every phase
// the selected blocks match the box moments through total degree three.
// A 4x4 tile neighborhood uses each phase once. See RESULTS.md.
__global__ void downCoverage(cudaTextureObject_t input, cudaSurfaceObject_t out, int w, int h, int variant) {
    int x = blockIdx.x * blockDim.x + threadIdx.x;
    int y = blockIdx.y * blockDim.y + threadIdx.y;
    if (x >= w || y >= h) return;
    unsigned phase = ((x & 3) << 2) | (y & 3);
    if (variant == 1) phase = (unsigned)(ign_cuda(x, y) * 16.0f);
    float4 sum = make_float4(0, 0, 0, 0);
    #pragma unroll
    for (unsigned i = 0; i < 16; i++) {
        unsigned r = __brev(i) >> 28;
        unsigned j = r ^ phase ^ ((variant != 2 && (__popc(i) & 1)) ? 15u : 0u);
        if (variant == 3) { // equally expensive regular grid
            sum = add4(sum, tex2D<float4>(input, x*32 + (i&3)*8 + 4.f, y*32 + (i>>2)*8 + 4.f));
        } else {
            sum = add4(sum, tex2D<float4>(input, x*32 + 2*j + 1.f, y*32 + 2*i + 1.f));
        }
    }
    sum = mul4(sum, 255.f / 16.f);
    uchar4 c = make_uchar4(sum.x + .5f, sum.y + .5f, sum.z + .5f, sum.w + .5f);
    surf2Dwrite(c, out, x * sizeof(uchar4), y);
}

__global__ void genLines(cudaSurfaceObject_t out, int w, int h, int phase) {
    int x = blockIdx.x * blockDim.x + threadIdx.x;
    int y = blockIdx.y * blockDim.y + threadIdx.y;
    if (x >= w || y >= h) return;
    unsigned char c = ((x & 31) == phase) ? 255 : 0;
    surf2Dwrite(make_uchar4(c,c,c,255), out, x * sizeof(uchar4), y);
}
