// Reuse the exact same scene, residual and reconstruction kernels for all methods.
#define HYPERBLUR_LIBRARY
#include "hyperblur_cuda_bench.cu"
#include "coverage.cuh"
#include <random>
#include <numeric>

int main() {
    cudaDeviceProp device{};
    CUDA_CHECK(cudaGetDeviceProperties(&device, 0));
    printf("device %s CUDA %d\n", device.name, CUDART_VERSION);
    constexpr int W=3840, H=2160, S=32, cw=(W+S-1)/S, ch=(H+S-1)/S;
    constexpr float sigma=64;
    GpuTex src[4], output, reference[4], scratch, levels[6], filtered, history;
    dim3 block(16,16), full((W+15)/16,(H+15)/16), coarse((cw+15)/16,(ch+15)/16);
    output.init(W,H); scratch.init(W,H); filtered.init(cw,ch); history.init(cw,ch);
    for (int i=1; i<=5; ++i) levels[i].init((W+(1<<i)-1)>>i,(H+(1<<i)-1)>>i);
    auto taps = makeBilinearTaps(sigma);
    CUDA_CHECK(cudaMemcpyToSymbol(c_taps,taps.data(),taps.size()*sizeof(float2)));
    for (int n=0; n<4; n++) {
        src[n].init(W,H); reference[n].init(W,H);
        k_gen_scene<<<full,block>>>(src[n].surf,W,H,1.5f+n*.3f);
        k_bilin_gauss_h<<<full,block>>>(src[n].tex,scratch.surf,W,H,taps.size()-1);
        k_bilin_gauss_v<<<full,block>>>(scratch.tex,reference[n].surf,W,H,taps.size()-1);
    }
    CUDA_CHECK(cudaDeviceSynchronize());
    taps = makeBilinearTaps(sqrtf(4.f-5.f/12+1.f/(12*S*S)));
    CUDA_CHECK(cudaMemcpyToSymbol(c_taps,taps.data(),taps.size()*sizeof(float2)));
    const char *names[]={"coverage","random_phase","bit_reverse","grid16","dense","box_chain","ring4","ring8"};
    constexpr int count=sizeof(names)/sizeof(*names);
    auto run = [&](int method,int frame,bool reconstruct) {
        auto input=src[frame].tex;
        if (method < 4) {
            downCoverage<<<coarse,block>>>(input,levels[5].surf,cw,ch,method);
        } else if (method==4) {
            k_hyperblur_down_32x_warp<<<dim3(cw,ch),32>>>(input,levels[5].surf,cw,ch);
        } else if (method==5) {
            for (int i=1; i<=5; ++i) {
                int w=levels[i].W,h=levels[i].H;
                k_box_down_2x<<<dim3((w+15)/16,(h+15)/16),block>>>(i==1?input:levels[i-1].tex,levels[i].surf,w,h);
            }
        } else {
            k_hyperblur_down_bnrc<<<coarse,block>>>(input,levels[5].surf,cw,ch,S,method==7,0,0);
        }
        k_coarse_fused_residual<<<coarse,block>>>(levels[5].tex,filtered.surf,history.tex,cw,ch,taps.size()-1,0,.22f,1.25f);
        if (reconstruct) k_cubic_upsample<<<full,block>>>(filtered.tex,output.surf,cw,ch,W,H,S);
    };
    std::vector<float> samples[2*count];
    std::vector<int> order(2*count);
    std::iota(order.begin(),order.end(),0);
    std::mt19937 random(1009);
    cudaEvent_t start,stop;
    CUDA_CHECK(cudaEventCreate(&start));
    CUDA_CHECK(cudaEventCreate(&stop));
    for (int iter=-12;iter<60;iter++) {
        std::shuffle(order.begin(),order.end(),random);
        for (int i:order) {
            CUDA_CHECK(cudaEventRecord(start));
            run(i%count,(iter+12)&3,i>=count);
            CUDA_CHECK(cudaEventRecord(stop));
            CUDA_CHECK(cudaEventSynchronize(stop));
            float ms;
            CUDA_CHECK(cudaEventElapsedTime(&ms,start,stop));
            if (iter>=0) samples[i].push_back(ms);
        }
    }
    for(int i=0;i<2*count;i++){
        auto &v=samples[i];
        printf("samples_ms %s %s",names[i%count],i>=count?"full":"prepass");
        for(auto t:v) printf(" %.6f",t);
        printf("\n");
        std::sort(v.begin(),v.end());
        printf("timing_ms %s %s median %.6f p95 %.6f\n",names[i%count],i>=count?"full":"prepass",(v[29]+v[30])/2,v[56]);
    }
    for (int i=0;i<count;i++) {
        for (int n=0;n<4;n++) {
            run(i,n,true);
            CUDA_CHECK(cudaDeviceSynchronize());
            printf("psnr %s %d %.4f\n",names[i],n,computePSNR(output,reference[n]));
        }
    }
    std::vector<uchar4> pixels(cw*ch);
    for(int phase=0;phase<32;phase++) {
        genLines<<<full,block>>>(src[0].surf,W,H,phase);
        for (int i=0;i<count;i++) {
            run(i,0,false);
            CUDA_CHECK(cudaMemcpy2DFromArray(pixels.data(),cw*4,filtered.arr,0,0,cw*4,ch,cudaMemcpyDeviceToHost));
            int sum=0;
            for(auto c:pixels) sum+=c.x;
            printf("stripe %s %d %.5f\n",names[i],phase,double(sum)/pixels.size());
        }
    }
    CUDA_CHECK(cudaDeviceReset());
    puts("BENCH_COMPLETE");
}
