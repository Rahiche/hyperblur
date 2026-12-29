// A separate replication of the knot experiment with the CUDA backend's
// original RGBA8 coarse field, ordinary residual and unguarded borders.
#define HYPERBLUR_LIBRARY
#include "hyperblur_cuda_bench.cu"
#include "coverage.cuh"
#include <numeric>
#include <random>

__constant__ unsigned char netF[16]={0,11,14,5,7,12,9,2,13,6,3,8,10,1,4,15};
__constant__ unsigned char netA[16]={0,11,7,12,9,2,14,5,1,10,6,13,8,3,15,4};
__constant__ unsigned char revA[16]={0,3,1,2,12,15,13,14,4,7,5,6,8,11,9,10};

__global__ void reduceNet(cudaTextureObject_t src, cudaSurfaceObject_t dst,
                          int w,int h,bool reversal) {
    int x=blockIdx.x*blockDim.x+threadIdx.x, y=blockIdx.y*blockDim.y+threadIdx.y;
    if (x>=w || y>=h) return;
    unsigned p=(x%4)*4+y%4;
    float4 sum=make_float4(0,0,0,0);
    #pragma unroll
    for (unsigned i=0;i<16;i++) {
        unsigned j=reversal ? ((__brev(i)>>28)^revA[p]) : (netF[i]^netA[p]);
        sum=add4(sum,tex2D<float4>(src,x*32+2*j+1.f,y*32+2*i+1.f));
    }
    sum=mul4(sum,255.f/16);
    surf2Dwrite(make_uchar4(sum.x+.5f,sum.y+.5f,sum.z+.5f,255),dst,x*4,y);
}

__device__ float4 weights(float t,float c) {
    float z=1-t;
    return make_float4(z*z*z/6-c*z,(4-6*t*t+3*t*t*t)/6-c*(3*t-2),
                       (4-6*z*z+3*z*z*z)/6-c*(1-3*t),t*t*t/6-c*t);
}

__global__ void knots(cudaTextureObject_t input,cudaSurfaceObject_t output,int w,int h,float c) {
    int x=blockIdx.x*blockDim.x+threadIdx.x,y=blockIdx.y*blockDim.y+threadIdx.y;
    if (x>=w || y>=h) return;
    float u=x*.5f-.5f,v=y*.5f-.5f;
    float a=floorf(u),b=floorf(v);
    float4 wx=weights(u-a,c),wy=weights(v-b,c);
    float gx=wx.x+wx.y,gy=wy.x+wy.y;
    float x0=a-.5f+wx.y/gx,x1=a+1.5f+wx.w/(1-gx);
    float y0=b-.5f+wy.y/gy,y1=b+1.5f+wy.w/(1-gy);
    auto top=lerp4(tex2D<float4>(input,x1,y0),tex2D<float4>(input,x0,y0),gx);
    auto bottom=lerp4(tex2D<float4>(input,x1,y1),tex2D<float4>(input,x0,y1),gx);
    surf2Dwrite(lerp4(bottom,top,gy),output,x*sizeof(float4),y);
}

__global__ void drawKnots(cudaTextureObject_t src,cudaSurfaceObject_t dst,int w,int h) {
    int x=blockIdx.x*blockDim.x+threadIdx.x,y=blockIdx.y*blockDim.y+threadIdx.y;
    if (x>=w || y>=h) return;
    auto c=mul4(tex2D<float4>(src,(x+.5f)/16+.5f,(y+.5f)/16+.5f),255.f);
    surf2Dwrite(make_uchar4(c.x+.5f,c.y+.5f,c.z+.5f,255),dst,x*4,y);
}

int main() {
    constexpr int W=3840,H=2160,S=32,CW=120,CH=68,KW=2*CW+1,KH=2*CH+1;
    dim3 block(16,16),full((W+15)/16,(H+15)/16),coarse((CW+15)/16,(CH+15)/16),
         expanded((KW+15)/16,(KH+15)/16);
    GpuTex src[4],low,filtered,out,history,ref[4],scratch,table;
    cudaChannelFormatDesc desc=cudaCreateChannelDesc<float4>();
    CUDA_CHECK(cudaMallocArray(&table.arr,&desc,KW,KH,cudaArraySurfaceLoadStore));
    cudaResourceDesc res{};
    res.resType=cudaResourceTypeArray;
    res.res.array.array=table.arr;
    cudaTextureDesc td{};
    td.addressMode[0]=td.addressMode[1]=cudaAddressModeClamp;
    td.filterMode=cudaFilterModeLinear;
    td.readMode=cudaReadModeElementType;
    CUDA_CHECK(cudaCreateTextureObject(&table.tex,&res,&td,nullptr));
    CUDA_CHECK(cudaCreateSurfaceObject(&table.surf,&res));
    low.init(CW,CH); filtered.init(CW,CH); history.init(CW,CH);
    out.init(W,H); scratch.init(W,H);
    auto taps=makeBilinearTaps(64);
    CUDA_CHECK(cudaMemcpyToSymbol(c_taps,taps.data(),taps.size()*sizeof(float2)));
    for (int i=0;i<4;i++) {
        src[i].init(W,H); ref[i].init(W,H);
        k_gen_scene<<<full,block>>>(src[i].surf,W,H,1.5f+i*.3f);
        k_bilin_gauss_h<<<full,block>>>(src[i].tex,scratch.surf,W,H,taps.size()-1);
        k_bilin_gauss_v<<<full,block>>>(scratch.tex,ref[i].surf,W,H,taps.size()-1);
    }
    CUDA_CHECK(cudaDeviceSynchronize());
    taps=makeBilinearTaps(sqrtf(4.f-5.f/12+1.f/(12*S*S)));
    CUDA_CHECK(cudaMemcpyToSymbol(c_taps,taps.data(),taps.size()*sizeof(float2)));
    auto draw=[&](int m,int f) {
        if(m/3<2) reduceNet<<<coarse,block>>>(src[f].tex,low.surf,CW,CH,m/3==1);
        else if(m/3==2) k_hyperblur_down_32x_warp<<<dim3(CW,CH),32>>>(src[f].tex,low.surf,CW,CH);
        else downCoverage<<<coarse,block>>>(src[f].tex,low.surf,CW,CH,0);
        k_coarse_fused_residual<<<coarse,block>>>(low.tex,filtered.surf,history.tex,CW,CH,taps.size()-1,0,.22f,1.25f);
        if (m%3==0) k_cubic_upsample<<<full,block>>>(filtered.tex,out.surf,CW,CH,W,H,S);
        else {
            knots<<<expanded,block>>>(filtered.tex,table.surf,KW,KH,m%3==1 ? 0.f : 513.f/24576);
            drawKnots<<<full,block>>>(table.tex,out.surf,W,H);
        }
    };
    const char* methods[]={"spectral","reversal","dense","original"};
    const char* modes[]={"cubic","plain","fitted"};
    std::vector<float> samples[12];
    std::vector<int> order(12);
    std::iota(order.begin(),order.end(),0);
    std::mt19937 random(1009);
    cudaEvent_t start,stop;
    CUDA_CHECK(cudaEventCreate(&start));
    CUDA_CHECK(cudaEventCreate(&stop));
    for(int r=-16;r<100;r++) {
        std::shuffle(order.begin(),order.end(),random);
        for(int m:order) {
            CUDA_CHECK(cudaEventRecord(start));
            draw(m,(r+16)%4);
            CUDA_CHECK(cudaEventRecord(stop));
            CUDA_CHECK(cudaEventSynchronize(stop));
            float ms;
            CUDA_CHECK(cudaEventElapsedTime(&ms,start,stop));
            if(r>=0) samples[m].push_back(ms);
        }
    }
    std::vector<unsigned char> base(W*H*4),pixels(W*H*4);
    for(int m=0;m<12;m++) {
        auto &v=samples[m];
        printf("samples_ms %s %s",methods[m/3],modes[m%3]);
        for(float t:v) printf(" %.6f",t);
        printf("\n");
        std::sort(v.begin(),v.end());
        printf("timing_ms %s %s %.6f %.6f\n",methods[m/3],modes[m%3],(v[49]+v[50])/2,v[94]);
        for(int f=0;f<4;f++) {
            draw(m-m%3,f);
            CUDA_CHECK(cudaMemcpy2DFromArray(base.data(),W*4,out.arr,0,0,W*4,H,cudaMemcpyDeviceToHost));
            draw(m,f);
            CUDA_CHECK(cudaMemcpy2DFromArray(pixels.data(),W*4,out.arr,0,0,W*4,H,cudaMemcpyDeviceToHost));
            int worst=0;
            long long total=0;
            for(size_t i=0;i<pixels.size();i++) if(i%4!=3) {
                int e=std::abs(int(pixels[i])-base[i]);
                worst=std::max(worst,e); total+=e;
            }
            printf("quality %s %s %d psnr %.5f cubic_mae %.8f cubic_max %d\n",
                   methods[m/3],modes[m%3],f,computePSNR(out,ref[f]),double(total)/(W*H*3),worst);
        }
    }
    printf("KNOTS_COMPLETE\n");
}
