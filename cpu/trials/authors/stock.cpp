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

int main(int argc, char **argv) {
    if (argc != 8) return 1;
    const string dir=argv[1], label=argv[2];
    int order=stoi(argv[3]), radius=stoi(argv[4]), pad=stoi(argv[5]);
    unsigned seed=stoul(argv[6]);
    int repeat=stoi(argv[7]);
    constexpr int W=256, H=256;
    int w=W+2*pad,h=H+2*pad;
    vector<string> names;
    ifstream list(dir+"/stock-names");
    string line;
    while(getline(list,line))names.push_back(line);
    if (names.empty())return 2;
    vector<vector<unsigned char>> images(names.size(),vector<unsigned char>(W*H*4));
    for(int j=0;j<int(names.size());++j){
        ifstream in(dir+"/stock-src-"+names[j]+".rgba",ios::binary);
        if(!in.read((char*)images[j].data(),images[j].size()))return 3;
    }
    vector<unsigned char> pack(W*H*4,255);
    auto start=Clock::now();
    Buffer<float> input(w,h,3),output(w,h,3);
    Var x("x"),y("y"),c("c");
    SlidingConv gf("gf",w,h,3);
    gf(x,y,c)=input(x,y,c);
    // Demo Gaussian with invariant normalization cached by radius.
    auto kernel=[](int r,double offset,int i) {
        static double norm[1024]={};
        if(r<0||r>=1024||offset!=0.)abort();
        if(!norm[r]) for(int j=-r;j<=r;++j)norm[r]+=exp(-.5*j*j/(32.*32.));
        return exp(-.5*i*i/(32.*32.))/norm[r];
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
    double setup=ms(start,Clock::now());
    cerr<<"prepared "<<label<<" "<<setup<<" ms "<<get_jit_target_from_environment().to_string()<<endl;
    vector<int> ids(names.size());
    iota(ids.begin(),ids.end(),0);
    mt19937 rng(seed);
    cout<<"method,order,radius,pad,trial,scene,setup_ms,realize_ms,total_ms,checksum"<<endl;
    for (int t=-2;t<repeat;++t) {
        shuffle(ids.begin(),ids.end(),rng);
        for(int j:ids){
            auto &data=images[j];
            auto pre=Clock::now();
            for(int channel=0;channel<3;++channel) for(int iy=0;iy<h;++iy){
                auto src=data.data()+4*clamp(iy-pad,0,H-1)*W+channel;
                auto dst=&input(0,iy,channel);
                for(int ix=0;ix<pad;++ix)dst[ix]=src[0]*(1.f/255);
                for(int ix=0;ix<W;++ix)dst[pad+ix]=src[4*ix]*(1.f/255);
                for(int ix=0;ix<pad;++ix)dst[W+pad+ix]=src[(W-1)*4]*(1.f/255);
            }
            input.set_host_dirty();
            auto a=Clock::now();
            gf.realize(output);
            auto b=Clock::now();
            for(int channel=0;channel<3;++channel) for(int iy=0;iy<H;++iy){
                auto src=&output(pad,iy+pad,channel);
                auto dst=pack.data()+4*iy*W+channel;
                for(int ix=0;ix<W;++ix)dst[4*ix]=static_cast<unsigned char>(clamp(src[ix]*255.f+.5f,0.f,255.f));
            }
            auto end=Clock::now();
            unsigned long long checksum=0;
            for(size_t i=0;i<pack.size();i+=103)checksum=checksum*31+pack[i];
            cout<<setprecision(10)<<label<<","<<order<<","<<radius<<","<<pad<<","<<t<<","<<names[j]<<","<<setup<<","<<ms(a,b)<<","<<ms(pre,end)<<","<<checksum<<endl;
            if(t==repeat-1){
                if(!all_of(output.begin(),output.end(),[](float v){return isfinite(v);}))return 4;
                ofstream out(dir+"/"+label+"-"+names[j]+".out",ios::binary);
                if(!out.write((char*)pack.data(),pack.size()))return 5;
            }
        }
    }
}
