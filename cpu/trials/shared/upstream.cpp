// External driver only. All filtering and scheduling are in Fukushima Lab's files.
#include "src/SlidingConv.h"
#include <fstream>
#include <chrono>
#include <random>
#include <iostream>
#include <iomanip>
#include <algorithm>
#include <numeric>
#include <cmath>
#include <vector>

using namespace std;
using namespace Halide;
using Clock = chrono::steady_clock;
double ms(Clock::time_point t, Clock::time_point end) {
    return chrono::duration<double,milli>(end-t).count();
}


struct Job {
    int W,H,w,h,pad;
    Buffer<float> input,output;
    SlidingConv gf;
    Job(int W,int H,int order,int radius,int pad):W(W),H(H),w(W+2*pad),h(H+2*pad),pad(pad),
        input(w,h,3),output(w,h,3),gf("gf",w,h,3) {
    Var x("x"), y("y"), c("c");
    const string label="loop";
    
    gf(x,y,c)=input(x,y,c);
    // Demo Gaussian with invariant normalization cached by radius.
    auto kernel=[](int r,double offset,int i) {
        static double norm[1024]={};
        if(r<0||r>=1024||offset!=0.)abort();
        if(!norm[r]) for(int j=-r;j<=r;++j)norm[r]+=exp(-.5*j*j/(64.*64.));
        return exp(-.5*i*i/(64.*64.))/norm[r];
    };
    gf.set_kernel(kernel).set_order(order).set_radius(radius)
        .set_optimizeCoeff(true).set_algorithm(SlidingAlgorithm::DCT5);
    if(label.find("loop") != string::npos || label.find("u8") != string::npos) {
        gf.scheduleX().tile(w/2,16).parallel({XO,YO,C}).reorder({XI,YI,XO,YO,C});
        if(label.find("u8") != string::npos)gf.scheduleX().unroll(XI,8);
        gf.scheduleY().tile(16,h/2).parallel({XO,YO,C}).reorder({YI,XI,XO,YO,C}).vectorize(XI);
    } else {
        gf.cpu_auto_schedule();
        if (label.find("tile")!=string::npos) gf.scheduleX().tile(128,16);
    }
    gf.prepareForRealize();

    }
    const float *apply(const unsigned char *data) {
            for(int channel=0;channel<3;++channel) for(int iy=0;iy<h;++iy){
                auto src=data+4*clamp(iy-pad,0,H-1)*W+channel;
                auto dst=&input(0,iy,channel);
                for(int ix=0;ix<pad;++ix)dst[ix]=src[0]*(1.f/255);
                for(int ix=0;ix<W;++ix)dst[pad+ix]=src[4*ix]*(1.f/255);
                for(int ix=0;ix<pad;++ix)dst[W+pad+ix]=src[(W-1)*4]*(1.f/255);
            }
            input.set_host_dirty();

        gf.realize(output);
        return &output(pad,pad,0);
    }
};
extern "C" {
Job* newSlide(int w,int h,int n,int r,int pad){return new Job(w,h,n,r,pad);}
void dropSlide(Job *a){delete a;}
const float *applySlide(Job *a,const unsigned char *src){return a->apply(src);}
}
