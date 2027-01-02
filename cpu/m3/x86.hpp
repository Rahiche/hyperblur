// SSE4.1 version of the tile and Q3 ramp primitives in blur_cpu.cpp.
inline Color collapse(__m128i v,float scale){
    auto sum=_mm_add_epi32(_mm_cvtepu16_epi32(v),
                           _mm_cvtepu16_epi32(_mm_srli_si128(v,8)));
    return _mm_cvtepi32_ps(sum)*scale;
}

inline Color sparseTile(const Pixel *p,int w,const int *offset){
    auto a=_mm_setzero_si128(), b=a;
    for(int i=0;i<16;i++){
        auto row=p+offset[i];
        auto l=_mm_loadl_epi64(reinterpret_cast<const __m128i *>(row));
        auto h=_mm_loadl_epi64(reinterpret_cast<const __m128i *>(row+w));
        a=_mm_add_epi16(a,_mm_cvtepu8_epi16(l));
        b=_mm_add_epi16(b,_mm_cvtepu8_epi16(h));
    }
    return collapse(_mm_add_epi16(a,b),1.f/64);
}

inline Color denseTile(const Pixel *p,int w){
    auto a=_mm_setzero_si128(), b=a, c=a, d=a, z=a;
    for(int y=0;y<S;y++){
        auto row=reinterpret_cast<const __m128i *>(p+y*w);
        for(int i=0;i<8;i+=2){
            auto lo=_mm_loadu_si128(row+i), hi=_mm_loadu_si128(row+i+1);
            a=_mm_add_epi16(a,_mm_unpacklo_epi8(lo,z));
            b=_mm_add_epi16(b,_mm_unpackhi_epi8(lo,z));
            c=_mm_add_epi16(c,_mm_unpacklo_epi8(hi,z));
            d=_mm_add_epi16(d,_mm_unpackhi_epi8(hi,z));
        }
    }
    return collapse(_mm_add_epi16(a,b),1.f/1024)+collapse(_mm_add_epi16(c,d),1.f/1024);
}

inline __m128i knot(Color c){
    auto v=_mm_cvtps_epi32(c*8.f);
    return _mm_packus_epi32(v,v);
}

inline void ramp(Pixel *dst,__m128i a,__m128i b){
    auto delta=_mm_sub_epi16(b,a);
    auto first=_mm_add_epi16(_mm_add_epi16(_mm_slli_epi16(a,5),delta),_mm_set1_epi16(128));
    auto p=_mm_unpacklo_epi64(first,_mm_add_epi16(first,_mm_slli_epi16(delta,1)));
    auto step=_mm_slli_epi16(delta,2);
    for(int i=0;i<4;i++){
        auto q=_mm_add_epi16(p,step);
        auto pixels=_mm_packus_epi16(_mm_srli_epi16(p,8),_mm_srli_epi16(q,8));
        _mm_storeu_si128(reinterpret_cast<__m128i *>(dst)+i,pixels);
        p=_mm_add_epi16(q,step);
    }
}

inline Pixel pixel(Color c){
    using Int4 = int __attribute__((ext_vector_type(4)));
    return __builtin_convertvector((Int4)_mm_cvtps_epi32(c),Pixel);
}

inline __m128i endpoint(int v){ return _mm_set1_epi16(v*8); }

// Full-image rolling sums. The largest vertical and square sums fit in
// 16 and 32 bits per channel respectively, including the 129x129 pass.
struct Boxes {
    using Column = uint16_t __attribute__((ext_vector_type(4)));
    using Total = int32_t __attribute__((ext_vector_type(4)));
    int w,h;
    Image intermediate;
    std::vector<Column> columns;

    Boxes(int width,int height):w(width),h(height),intermediate(w*h),columns(w){}
    template<int k> void box(const Image &in,Image &out){
        constexpr int radius=k/2;
        std::fill(columns.begin(),columns.end(),Column{});
        for(int y=-radius;y<=radius;y++){
            auto row=in.data()+std::max(0,y)*w;
            for(int x=0;x<w;x++) columns[x]+=__builtin_convertvector(row[x],Column);
        }
        for(int y=0;y<h;y++){
            if(y>0){
                auto top=in.data()+std::max(0,y-radius-1)*w;
                auto bottom=in.data()+std::min(h-1,y+radius)*w;
                for(int x=0;x<w;x++) columns[x]+=__builtin_convertvector(bottom[x],Column)
                    -__builtin_convertvector(top[x],Column);
            }
            auto col=[this](int x){ return __builtin_convertvector(columns[x],Total); };
            Total sum=col(0)*(radius+1);
            for(int x=1;x<=radius;x++) sum+=col(x);
            auto row=out.data()+y*w;
            for(int x=0;x<w;x++){
                row[x]=pixel(__builtin_convertvector(sum,Color)*(1.f/(k*k)));
                sum+=col(std::min(w-1,x+radius+1))-col(std::max(0,x-radius));
            }
        }
    }
    void run(const Image &src,Image &dst){
        box<127>(src,dst);
        box<129>(dst,intermediate);
        box<127>(intermediate,dst);
    }
};

Image procedural(int w,int h,bool grain){
    Image buf(w*h);
    uint32_t state=1792523;
    for(int y=0;y<h;y++) for(int x=0;x<w;x++){
        state=state*1664525u+1013904223u;
        int v=grain?int(state>>26)-32:0;
        int spot=(x-w/3)*(x-w/3)+(y-h/3)*(y-h/3)<(h/7)*(h/7)?64:0;
        buf[y*w+x]=Pixel{uint8_t(40+100*x/w+spot+v),uint8_t(60+70*y/h+spot+v),
                         uint8_t(180-80*x/w-v),255};
    }
    return buf;
}
constexpr const char *names[]={"gradient","grain","ui","ui_shift"};
constexpr const char *boxesLabel="rolling_3box";
