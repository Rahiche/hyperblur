// Call upstream libraries as-is. Decode and disk IO handled by the driver.
#include <opencv2/core.hpp>
#include <opencv2/imgproc.hpp>
#include <memory>
#include <algorithm>
#include <cmath>
extern "C" {
#include "gaussian_conv_deriche.h"
#include "gaussian_conv_fir.h"
#include "gaussian_conv_vyv.h"
}
extern "C" int prepare_cv(){
    cv::setNumThreads(0);
    return cv::getNumThreads()==1 && cv::useOptimized();
}
extern "C" int upstream(const uint8_t *src,uint8_t *dest,int w,int h,int sigma,int method) {
    if(method<2 || method==6){
        cv::Mat x(h,w,CV_8UC4,(void*)src),y(h,w,CV_8UC4,dest),tmp,filtered;
        x.convertTo(tmp,method==1?CV_32F:CV_64F);
        int k=10*sigma+1;
        if (method==6) {
            cv::Mat g=cv::getGaussianKernel(k,sigma,CV_64F);
            cv::Mat z;
            cv::filter2D(tmp,z,-1,g.t(),cv::Point(-1,-1),0,cv::BORDER_REPLICATE);
            cv::filter2D(z,filtered,-1,g,cv::Point(-1,-1),0,cv::BORDER_REPLICATE);
        } else cv::GaussianBlur(tmp,filtered,cv::Size(k,k),sigma,sigma,cv::BORDER_REPLICATE);
        filtered.convertTo(y,CV_8U);
        return 0;
    }
    int pad=method>=10 ? sigma*5 : 0;
    int W=w+pad*2,H=h+pad*2;
    std::unique_ptr<double[]> a(new double[3*W*H]),b(new double[3*W*H]);
    for(int c=0;c<3;c++)for(int y=0;y<H;y++){
        auto p=a.get()+(H*c+y)*W;
        auto q=src+std::clamp(y-pad,0,h-1)*w*4+c;
        for (int x=0;x<W;x++)p[x]=q[4*std::clamp(x-pad,0,w-1)];
    }
    if (method == 19) {
        std::unique_ptr<double[]> row(new double[W]);
        fir_coeffs c;
        if (!fir_precomp(&c,sigma,2*std::erfc((5.-.5/sigma)/std::sqrt(2.))) || c.radius!=pad) return 1;
        fir_gaussian_conv_image(c,b.get(),row.get(),a.get(),W,H,3);
        fir_free(&c);
    } else if(method%10==4) {
        std::unique_ptr<double[]> row(new double[2*std::max(W,H)+12]);
        deriche_coeffs coeffs;
        deriche_precomp(&coeffs,sigma,4,1.e-9);
        deriche_gaussian_conv_image(coeffs,b.get(),row.get(),a.get(),W,H,3);
    } else {
        vyv_coeffs coeffs;
        vyv_precomp(&coeffs,sigma,method%10,1.e-9);
        vyv_gaussian_conv_image(coeffs,b.get(),a.get(),W,H,3);
    }
    for(int c=0;c<3;c++)for(int y=0;y<h;y++){
        auto p=b.get()+(c*H+y+pad)*W+pad;
        auto q=dest+4*w*y+c;
        for(int x=0;x<w;x++)q[x*4]=std::clamp(p[x]+.5,0.,255.);
    }
    for(int i=0;i<w*h;i++)dest[i*4+3]=255;
    return 0;
}
