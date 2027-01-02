// A one-dimensional variation test in each direction, prior to abs.
// Average perpendicular to the variation over three tiles with weights 1:2:1.
using V4=float32x4_t;
struct Profiles { V4 x[24],y[24]; };
std::vector<Profiles> profiles;
void coherence(float threshold) {
    const int n=sigma/4;
    tx=(w+sigma-1)/sigma;
    ty=(h+sigma-1)/sigma;
    profiles.resize(tx*ty);
    tiles.resize(tx*ty*2);
    for(int i=0;i<tx;i++)for(int j=0;j<ty;j++){
        auto &out=profiles[i*ty+j];
        for(int r=0;r<n;++r)out.y[r]=V4{};
        for(int r=0;r<n;++r){
            int ix=std::min(nx-1,guard+i*n+r);
            auto p=buffer.data()+4*(ix*py+guard+j*n);
            int qmax=std::min(n,ny-guard-j*n)-1;
            V4 sum={};
            for(int q=0;q<n;++q){
                auto pixel=vcvtq_n_f32_s32(vreinterpretq_s32_f32(vld1q_f32(p+4*std::min(qmax,q))),24);
                out.y[q]+=pixel;
                sum+=pixel;
            }
            out.x[r]=sum;
        }
    }
    auto block=[&](int i,int j)->const Profiles&{
        return profiles[std::clamp(i,0,tx-1)*ty+std::clamp(j,0,ty-1)];
    };
    for(int i=0;i<tx;i++)for(int j=0;j<ty;j++){
        auto measure=[&](const V4* a,const V4* b,const V4* c) {
            V4 r={}, s={},t={};
            for(int k=0;k<n;k++){
                V4 v=(a[k]+c[k])+2*b[k];
                if(k>1) t+=vabsq_f32(v+r-2*s);
                r=s; s=v;
            }
            return t*float(0.25/(n*(n-2)));
        };
        const auto &p=block(i,j);
        auto x=measure(block(i,j-1).x,p.x,block(i,j+1).x);
        auto y=measure(block(i-1,j).y,p.y,block(i+1,j).y);
        tiles[i*ty+j]=x;
        tiles[tx*ty+i*ty+j]=y;
    }
    anyRisk=false;
    auto factor=1.f/3;
    for(int i=0;i<tx;i++)for(int j=0;j<ty;j++){
        auto v=[&](int q){return tiles[tx*ty+i*ty+std::clamp(q,0,ty-1)];};
        profiles[i*ty+j].x[0]=vmaxq_f32(tile(i-1,j)+tile(i,j)+tile(i+1,j),v(j-1)+v(j)+v(j+1))*factor;
    }
    for(int i=0;i<tx*ty;i++){
        auto score=profiles[i].x[0];
        anyRisk |= vmaxvq_f32(score)>=threshold;
        tiles[tx*ty+i]=score;
    }
}
