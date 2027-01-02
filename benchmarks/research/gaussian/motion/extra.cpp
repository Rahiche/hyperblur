#include "area.h"
extern "C" void extra(const uint8_t *src,uint8_t *dst,int w,int h,double s,int t,int u) {
    hb::Area plan(w,h,t,u,s);
    plan.apply(src,w*4,dst,w*4);
}
