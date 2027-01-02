#include <stdint.h>
#include <string.h>
#include <assert.h>
#define ARCH_AARCH64 1
#include "ass_bitmap.h"
extern void ass_shrink_horz16_neon(int16_t *,const int16_t *,size_t,size_t);

int ass_frame(uint8_t *x, uint8_t *y, int w, int h, int pad, double s) {
    BitmapEngine e = ass_bitmap_engine_init(ASS_CPU_FLAG_ALL);
    if ((void*)e.shrink_horz!=(void*)ass_shrink_horz16_neon) return 1;
    for(int c=0;c<3;c++){
        Bitmap b = {0};
        if (!ass_alloc_bitmap(&e,&b,w+2*pad,h+2*pad,false)) return 2;
        b.left=b.top=-pad;
        for(int j=0; j<b.h; ++j) {
            int iy=j<pad?0:j>=pad+h?h-1:j-pad;
            const uint8_t *u=x+4*w*iy+c;
            uint8_t *v=b.buffer+j*b.stride;
            memset(v,u[0],pad);
            for(int i=0;i<w;++i) v[pad+i]=u[4*i];
            memset(v+pad+w,u[4*(w-1)],pad);
        }
        if(!ass_gaussian_blur(&e,&b,s*s,s*s))return 3;
        assert(b.top<=0 && b.left<=0 && b.w+b.left>=w && b.h+b.top>=h);
        for(int j=0;j<h;++j){
            const uint8_t *src=b.buffer+(j-b.top)*b.stride-b.left;
            uint8_t *dst=y+4*w*j+c;
            for(int i=0;i<w;++i) dst[4*i]=src[i];
        }
        ass_free_bitmap(&b);
    }
    for(int i=0;i<w*h;i++)y[4*i+3]=255;
    return 0;
}
