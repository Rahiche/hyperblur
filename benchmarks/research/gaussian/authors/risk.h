// Inside Spline<6>, on the same exact stride-four grid already used for queries.
// Measure axial oscillation averaged across sigma pixels in the transverse direction.
std::vector<float32x4_t> tiles;
int tx = 0, ty = 0;
bool anyRisk = false;
float32x4_t tile(int x,int y) const {
    return tiles[std::clamp(x,0,tx-1)*ty+std::clamp(y,0,ty-1)];
}
void assess(float threshold) {
    int size=sigma/4;
    tx=(w+sigma-1)/sigma;
    ty=(h+sigma-1)/sigma;
    tiles.resize(tx*ty*2);
    using V=float32x4_t;
    for(int i=0;i<tx;i++)for(int j=0;j<ty;j++){
        V across[24]={},down[24]={};
        for(int r=0;r<size;++r){
            int ix=std::min(nx-1,guard+i*size+r);
            auto p=buffer.data()+4*(ix*py+guard+j*size);
            int n=std::min(size,ny-guard-j*size);
            V sum={};
            for(int q=0;q<size;++q){
                auto pixel=vcvtq_n_f32_s32(vreinterpretq_s32_f32(vld1q_f32(p+4*std::min(n-1,q))),24);
                down[q]+=pixel;
                sum+=pixel;
            }
            across[r]=sum;
        }
        V u={},v={};
        for(int k=2;k<size;++k){
            u+=vabsq_f32((across[k]+across[k-2])-across[k-1]*2);
            v+=vabsq_f32((down[k]+down[k-2])-down[k-1]*2);
        }
        tiles[i*ty+j]=vmaxq_f32(u,v)*float(1./(size*(size-2)));
    }
    anyRisk=false;
    for(int i=0;i<tx;i++)for(int j=0;j<ty;j++){
        V a={};
        for(int r=-1;r<=1;++r)for(int k=-1;k<=1;++k)a+=tile(i+r,j+k);
        V measure=a*float(1./9.);
        tiles[tx*ty+i*ty+j]=measure;
        anyRisk |= vmaxvq_f32(measure)>=threshold;
    }
}
bool risky(int x,int y,int c,float threshold) const {
    if(!anyRisk)return false;
    auto p=tiles.data()+tx*ty;
    auto region=[&](int i,int j){return p[std::clamp(i,0,tx-1)*ty+std::clamp(j,0,ty-1)][c];};
    int i=x/sigma,j=y/sigma;
    return std::max({region(i,j),region(i-5,j),region(i+5,j),region(i,j-5),region(i,j+5)})>=threshold;
}
