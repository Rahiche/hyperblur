"""Generate just the wrappers in scratch, with no edits to the libraries."""

import sys
from pathlib import Path

d = Path(sys.argv[1])
a = Path("../authors")
x = (a / "sliding.cpp").read_text()
# Preserve kernel and schedule selection, including the original timing path's normalisation.
kernel = x[x.index("    SlidingConv gf") : x.index("    double setup")]
kernel = kernel.replace('SlidingConv gf("gf",w,h,3);', "")
packing = x[
    x.index("            for(int channel") : x.index("            auto a=Clock::now()")
]
(d / "upstream.cpp").write_text(
    x[: x.index("int main(")]
    + """
struct Job {
    int W,H,w,h,pad;
    Buffer<float> input,output;
    SlidingConv gf;
    Job(int W,int H,int order,int radius,int pad):W(W),H(H),w(W+2*pad),h(H+2*pad),pad(pad),
        input(w,h,3),output(w,h,3),gf("gf",w,h,3) {
    Var x("x"), y("y"), c("c");
    const string label="loop";
"""
    + kernel
    + """
    }
    const float *apply(const unsigned char *data) {
"""
    + packing.replace("data.data()", "data")
    + """
        gf.realize(output);
        return &output(pad,pad,0);
    }
};
extern "C" {
Job* newSlide(int w,int h,int n,int r,int pad){return new Job(w,h,n,r,pad);}
void dropSlide(Job *a){delete a;}
const float *applySlide(Job *a,const unsigned char *src){return a->apply(src);}
}
"""
)
x = (a / "ass.c").read_text()
# Callback runs after origin and extent are updated, before dither and byte rounding.
x = x.replace(
    "int ass_frame",
    """
static _Thread_local struct {
    Bitmap *bm;
    int16_t *out;
    int w,h,step;
} capture;
static void capture_pack(uint8_t *dst, ptrdiff_t stride, const int16_t *src, size_t width, size_t height){
    int x0=-capture.bm->left,y0=-capture.bm->top,step=capture.step;
    assert(x0>=0 && y0>=0 && x0+capture.w<=width && y0+capture.h<=height);
    for(int col=0;col<capture.w;) {
        int i=col+x0, start=i%step;
        int n=step-start;
        if(n>capture.w-col)n=capture.w-col;
        const int16_t *p=src+(i-start)*height+y0*step+start;
        for(int j=0;j<capture.h;j++)
            memcpy(capture.out+j*capture.w+col,p+j*step,n*sizeof(int16_t));
        col+=n;
    }
}
int ass_frame""",
).replace("uint8_t *y, int w", "int16_t *y, int w")
x = x.replace(
    "        b.left=b.top=-pad;",
    """        b.left=b.top=-pad;
        e.stripe_pack=capture_pack;
        capture.bm=&b; capture.step=1<<(e.align_order-1);
        capture.w=w; capture.h=h; capture.out=y+c*w*h;""",
)
x = (
    x[: x.index("        for(int j=0;j<h;++j){")]
    + """        ass_free_bitmap(&b);
    }
    return 0;
}
"""
)
(d / "precapture.c").write_text(x)
