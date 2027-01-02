// M3-only reconstruction and residual controls, with the same decoded source
// and unmodified 4-channel Pipeline::draw implementation in all conditions.
#include "reduced.cpp"

static std::array<float,R+1> ordinary(){
    // Normalized radius-six discrete Gaussian. Choose its parameter to match
    // the desired actual second moment AFTER truncation and normalization.
    double lo=0,hi=2;
    for(int t=0;t<80;t++){
        double lambda=(lo+hi)/2,tot=0,v=0;
        for(int x=-R;x<=R;x++){
            double a=std::exp(-lambda*x*x); tot+=a;v+=x*x*a;
        }
        if(v/tot>variance) lo=lambda; else hi=lambda;
    }
    double tot=0;std::array<float,R+1> r;
    for(int x=-R;x<=R;x++)tot+=std::exp(-lo*x*x);
    for(int x=0;x<=R;x++)r[x]=std::exp(-lo*x*x)/tot;
    return r;
}
extern "C" void chooseTaps(Bench *b,int alt,float *dst){
    b->p.taps=alt?ordinary():residual();
    std::copy(b->p.taps.begin(),b->p.taps.end(),dst);
}
extern "C" void probe(Bench *b,const Pixel *src,Pixel *dst,int mode,double *dt){
    auto& p=b->p;
    auto t0=Clock::now();
    reduce_decoded<8>(p,src);
    auto t1=Clock::now();
    p.filter();
    auto t2=Clock::now();
    if(mode==0)p.draw<fit16>(dst);
    else if(mode==1)p.draw<plain16>(dst);
    else if(mode==2)p.draw<cubic>(dst);
    else std::abort();
    auto t3=Clock::now();
    dt[0]=std::chrono::duration<double,std::milli>(t1-t0).count();
    dt[1]=std::chrono::duration<double,std::milli>(t2-t1).count();
    dt[2]=std::chrono::duration<double,std::milli>(t3-t2).count();
}
