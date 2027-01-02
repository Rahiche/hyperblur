// Inside Spline. Split only once, after the dense sweep. Four accumulators
// use exactly the same addition tree as the scalar point queries.
template<class T> struct Planes {
    std::unique_ptr<T[]> data;
    int n=0;
    void split(const std::vector<float>& src,int rows,int stride){
        if (!n) {
            n=rows*stride;
            data.reset(new T[n*4]);
        }
        for(int i=0;i<n;i+=4){
            const auto v=vld4q_f32(src.data()+4*i);
            for(int j=0;j<4;j++) {
                auto out=data.get()+n*j+i;
                if constexpr(std::is_same_v<T,float>) vst1q_f32(out,v.val[j]);
                else vst1q_s32(out,vreinterpretq_s32_f32(v.val[j]));
            }
        }
    }
    double dot(const Folded& a,const Folded& b,int c,int stride,bool exact)const{
        double z=exact?0:128;
        for(int i=0;i<a.n;i++){
            auto p=data.get()+n*c+(i+a.first)*stride+b.first;
            float64x2_t lo={},hi={};
            int j=0;
            for(;j+3<b.n;j+=4){
                float64x2_t u,v;
                if constexpr(std::is_same_v<T,float>){
                    auto x=vld1q_f32(p+j);
                    u=vcvt_f64_f32(vget_low_f32(x));
                    v=vcvt_high_f64_f32(x);
                }else{
                    auto x=vld1q_s32(p+j);
                    u=vcvtq_f64_s64(vmovl_s32(vget_low_s32(x)));
                    v=vcvtq_f64_s64(vmovl_high_s32(x));
                }
                lo=vfmaq_f64(lo,u,vld1q_f64(b.v+j));
                hi=vfmaq_f64(hi,v,vld1q_f64(b.v+j+2));
            }
            double v=exact?vaddvq_f64(lo+hi):vaddvq_f64(lo)+vaddvq_f64(hi);
            for(;j<b.n;j++)v+=double(p[j])*b.v[j];
            z+=v*a.v[i];
        }
        return z;
    }
};
Planes<float> grid,intermediate;
Planes<int32_t> integer;
void splitGrids(){
    grid.split(coarser,nx8,py8);
    if(nx_mid)intermediate.split(mid,nx_mid,py_mid);
    integer.split(buffer,nx,py);
}
double planarQuery(int x,int y,int channel,bool finer) {
    Folded a,b;
    fold(a,x,finer?nx_mid:nx8,true,finer);
    fold(b,y,finer?ny_mid:ny8,true,finer);
    return (finer?intermediate:grid).dot(a,b,channel,finer?py_mid:py8,false);
}
