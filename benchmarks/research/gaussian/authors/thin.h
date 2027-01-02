// Test the whole support of each moving endpoint residual. Use three
// transverse locations, preserving the sign of second differences.
__attribute__((noinline)) bool thin(int x,int y,int c) const {
    const int sigma=4*s;
    for(int axis=0;axis<2;axis++){
        int center=axis?x:y;
        int stride=axis?4:srcStride, step=axis?srcStride:4;
        int last=(axis?w:h)-1;
        int end=(axis?h:w)-1;
        auto a=image+c+std::max(0,center-sigma)*stride;
        auto b=image+c+center*stride;
        auto d=image+c+std::min(last,center+sigma)*stride;
        for(int sign : {-1,1}) {
            int mid=(axis?y:x)+sign*5*sigma;
            if(mid<-9 || mid>end+9)continue;
            int u=0,v=0;
            for(int pos=mid-9;pos<=mid+9;pos++){
                int off=std::clamp(pos,0,end)*step;
                int z=int(a[off])+b[off]+d[off];
                if(pos>=mid-7 && std::abs(z+u-2*v)>=3*96)return true;
                u=v;
                v=z;
            }
        }
    }
    return false;
}
