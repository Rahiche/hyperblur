// After a point query, check whether the hard cutoff splits a coherent edge.
// Adjacent pairs on either side, over five transverse samples. Source bytes,
// so the statistic can see thin lines smoothed away by stride four.
__attribute__((noinline)) int jump(int x,int y,int c) const {
    const int sigma=s*4;
    int worst=0;
    for(int axis=0;axis<2;axis++)for(int sign : {-1,1}){
        int v=0;
        const int end=(axis?y:x)+sign*5*sigma;
        const int extent=(axis?h:w)-1;
        if(end < -2 || end>extent+2) continue;
        const int a=std::clamp(end-sign,0,extent);
        const int b=std::clamp(end,0,extent);
        const int d=std::clamp(end+sign,0,extent);
        const int e=std::clamp(end+2*sign,0,extent);
        int st=axis?srcStride:4;
        for(int k=-2;k<=2;k++){
            int u=std::clamp((axis?x:y)+k*sigma/2,0,(axis?w:h)-1);
            auto p=image+u*(axis?4:srcStride)+c;
            v+=(int(p[a*st])+p[b*st]-p[d*st]-p[e*st])*(std::abs(k)==2?1:2);
        }
        worst=std::max(worst,std::abs(v));
    }
    return worst; // units of 1/16 code
}
