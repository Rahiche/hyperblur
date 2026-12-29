// Reuse the original harness' kernels, formats, weights and texture utilities.
#define HYPERBLUR_RENDER_LIBRARY
#include "verify_final.mm"

struct Variant {
    const char* name;
    // 0 coverage, 1 joint, 2 reverse, 3 shifted reverse, 8 parity half, 16 dense, 32 MPS
    unsigned rule;
    int lift; // 0 cubic, 1 direct linear, 2/4 centered cache, -1/-2 plain/fitted knots
};
static constexpr Variant methods[] = {
    {"old",0,0}, {"reverse",2,0}, {"reverse_a",3,0}, {"joint",1,0}, {"half",8,0},
    {"dense",16,0}, {"joint_linear",1,1}, {"joint_x2",1,2}, {"joint_x4",1,4},
    {"old_x4",0,4}, {"reverse_x4",2,4}, {"half_x4",8,4}, {"dense_x4",16,4}, {"mps",32,0},
    {"joint_plain",1,-1}, {"joint_fit",1,-2}, {"reverse_fit",2,-2}, {"dense_fit",16,-2}
};
constexpr unsigned count=sizeof(methods)/sizeof(methods[0]);

static void photo(id<MTLTexture> tex, NSString* name) {
    NSString* path=[@"../../apps/flutter_demo/assets/images/" stringByAppendingString:name];
    auto src=CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path],nullptr);
    if (!src) { NSLog(@"Missing %@",path); exit(1); }
    auto img=CGImageSourceCreateImageAtIndex(src,0,nullptr);
    auto cs=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    std::vector<uint8_t> bytes(tex.width*tex.height*4);
    auto ctx=CGBitmapContextCreate(bytes.data(),tex.width,tex.height,8,tex.width*4,cs,
                                    kCGBitmapByteOrder32Big|kCGImageAlphaPremultipliedLast);
    CGContextSetInterpolationQuality(ctx,kCGInterpolationHigh);
    CGContextDrawImage(ctx,CGRectMake(0,0,tex.width,tex.height),img);
    [tex replaceRegion:MTLRegionMake2D(0,0,tex.width,tex.height) mipmapLevel:0
             withBytes:bytes.data() bytesPerRow:tex.width*4];
    CGContextRelease(ctx); CGImageRelease(img); CGColorSpaceRelease(cs); CFRelease(src);
}

int main(int argc,char** argv) {
  @autoreleasepool {
    std::string mode=argc>1?argv[1]:"";
    if(mode!="motion" && mode!="quality" && mode!="time") return 1;
    bool motion=mode=="motion";
    uint32_t W=motion?1024:3840, H=motion?1024:2160, cw=(W+31)/32+4, ch=(H+31)/32+4;
    auto dev=MTLCreateSystemDefaultDevice();
    auto queue=[dev newCommandQueue];
    NSError* err=nil;
    auto lib=[dev newLibraryWithURL:[NSURL fileURLWithPath:@"phase_study.metallib"] error:&err];
    if(!lib) { NSLog(@"%@",err); return 2; }
    auto pipe=[&](NSString* name) {
        NSError* error=nil;
        auto state=[dev newComputePipelineStateWithFunction:[lib newFunctionWithName:name] error:&error];
        if(!state) { NSLog(@"%@ %@",name,error); exit(3); }
        return state;
    };
    auto gen=pipe(@"generate_test_image"), translate=pipe(@"study_input");
    auto base=pipe(@"coverage32"), study=pipe(@"study_reduce"), dense=pipe(@"hyperblur_direct_down_32x_simd");
    auto filter=pipe(@"coarse_fused_residual_gaussian"), cubic=pipe(@"cubic_guarded32");
    auto expand=pipe(@"study_expand"), linear=pipe(@"study_linear");
    auto knots=pipe(@"study_knots");
    auto refH=pipe(@"ref_gaussian_h"), refV=pipe(@"ref_gaussian_v");
    auto tex=[&](unsigned w,unsigned h,bool shared=false){return makeTex(dev,w,h,MTLPixelFormatRGBA8Unorm,shared);};
    id<MTLTexture> src[4];
    for(auto &s:src) s=tex(W,H);
    auto input=tex(W,H,true), dst=tex(W,H), out=tex(W,H,true);
    auto field=tex(cw,ch), reduced=tex(cw,ch);
    auto lift2=makeTex(dev,2*cw,2*ch,MTLPixelFormatRGBA16Float);
    auto lifted=makeTex(dev,2*cw+1,2*ch+1,MTLPixelFormatRGBA16Float);
    auto lift4=makeTex(dev,4*cw,4*ch,MTLPixelFormatRGBA16Float);
    auto mps=[[MPSImageGaussianBlur alloc] initWithDevice:dev sigma:64];
    mps.edgeMode=MPSImageEdgeModeClamp;
    int pairs;
    auto weights=makeBilinearGaussian(sqrt(4.-5./12+1./(12*32*32)),pairs,true);
    auto finish=[](id<MTLCommandBuffer> cb){
        [cb commit]; [cb waitUntilCompleted];
        if(cb.status!=MTLCommandBufferStatusCompleted) { NSLog(@"%@",cb.error); exit(4); }
        return (cb.GPUEndTime-cb.GPUStartTime)*1000;
    };
    const auto group=MTLSizeMake(16,16,1);
    auto dispatch=[&](id<MTLComputeCommandEncoder> e,id<MTLComputePipelineState> ps,
                      id<MTLTexture> from,id<MTLTexture> to){
        [e setComputePipelineState:ps]; [e setTexture:from atIndex:0]; [e setTexture:to atIndex:1];
        if(ps==dense) [e dispatchThreadgroups:MTLSizeMake(cw,ch,1) threadsPerThreadgroup:MTLSizeMake(32,1,1)];
        else [e dispatchThreads:MTLSizeMake(to.width,to.height,1) threadsPerThreadgroup:group];
    };
    auto generate=[&](int index,unsigned scene,unsigned frame){
        auto cb=[queue commandBuffer]; auto e=[cb computeCommandEncoder];
        BlurParams p={W,H,W,H,0,0,0,1,1,float(frame*9),float(frame*5),frame,scene};
        [e setBytes:&p length:sizeof(p) atIndex:0];
        if(scene==0 && !motion) {
            [e setComputePipelineState:gen]; [e setTexture:src[index] atIndex:0];
            [e dispatchThreads:MTLSizeMake(W,H,1) threadsPerThreadgroup:group];
        } else dispatch(e,translate,input,src[index]);
        [e endEncoding]; finish(cb);
    };
    auto run=[&](Variant m,int index,bool full){
        auto cb=[queue commandBuffer];
        if(m.rule==32) [mps encodeToCommandBuffer:cb sourceTexture:src[index] destinationTexture:dst];
        else {
            auto e=[cb computeCommandEncoder];
            BlurParams p={W,H,cw,ch,64,0,pairs,32,-2,0,0,0,m.rule};
            [e setBytes:&p length:sizeof(p) atIndex:0];
            dispatch(e,m.rule==16?dense:(m.rule==0||m.rule==2)?base:study,src[index],reduced);
            [e setBytes:weights.data() length:weights.size()*sizeof(Float2) atIndex:1];
            [e setComputePipelineState:filter]; [e setTexture:reduced atIndex:0]; [e setTexture:field atIndex:1];
            [e dispatchThreadgroups:MTLSizeMake((cw+15)/16,(ch+15)/16,1) threadsPerThreadgroup:group];
            auto fine=m.lift<0?lifted:m.lift==4?lift4:m.lift==2?lift2:field;
            if(m.lift<0) {
                p.residualSigma=m.lift==-2?1.f/48+1.f/(24*32*32):0.f;
                [e setBytes:&p length:sizeof(p) atIndex:0];
                dispatch(e,knots,field,fine);
            }
            if(m.lift>1) dispatch(e,expand,field,fine);
            if(full) dispatch(e,m.lift?linear:cubic,fine,dst);
            [e endEncoding];
        }
        return finish(cb);
    };
    std::cerr<<dev.name.UTF8String<<" "<<W<<"x"<<H<<" "<<mode<<"\n";
    std::cout<<std::fixed<<std::setprecision(7);
    if(mode=="time") {
        std::cout<<"method,pass,iteration,ms\n";
        for(int i=0;i<4;++i) generate(i,0,i);
        std::mt19937 rand(argc>2?atoi(argv[2]):42);
        std::vector<int> order;
        for(int m=0;m<count;++m) {
            order.push_back(m);
            if(methods[m].rule!=32 && methods[m].lift==0) order.push_back(m+count);
        }
        for(int i=-12;i<60;i++) @autoreleasepool {
            std::shuffle(order.begin(),order.end(),rand);
            for(int id:order) {
                auto m=methods[id%count]; bool full=id<count;
                double ms=run(m,(i+12)%4,full);
                if(i>=0) std::cout<<m.name<<","<<(full?"full":"field")<<","<<i<<","<<ms<<"\n";
            }
        }
        return 0;
    }
    if(mode=="quality") {
        auto tmp=makeTex(dev,W,H,MTLPixelFormatRGBA32Float);
        auto ref=makeTex(dev,W,H,MTLPixelFormatRGBA32Float,true);
        int radius;
        auto w=makeDiscreteGaussian(64,radius);
        std::cout<<"frame,method,psnr,max_error_255,rms_vs_joint_255,peak_vs_joint_255\n";
        for(unsigned f=0;f<6;f++) @autoreleasepool {
            if(f<4) generate(0,0,f);
            else {
                photo(input,f==4?@"tokyo_neon.jpg":@"alpine_golden.jpg");
                generate(0,1,0);
            }
            auto cb=[queue commandBuffer]; auto e=[cb computeCommandEncoder];
            BlurParams p={W,H,W,H,64,0,radius,1,0,0,0,0,0};
            [e setBytes:&p length:sizeof(p) atIndex:0]; [e setBytes:w.data() length:w.size()*sizeof(float) atIndex:1];
            dispatch(e,refH,src[0],tmp); dispatch(e,refV,tmp,ref);
            [e endEncoding]; finish(cb);
            auto rgb=readTextureRGBA32F(ref);
            run(methods[3],0,true); copyPrivateToShared(queue,dst,out);
            auto joint=readTextureRGBA8(out);
            for(auto m:methods) {
                run(m,0,true); copyPrivateToShared(queue,dst,out);
                auto pixels=readTextureRGBA8(out);
                auto q=computeMetrics(rgb,pixels,W,H,0);
                double sq=0,peak=0;
                for(size_t i=0;i<joint.size();i++) {
                    double diff=255.*(pixels[i]-joint[i]);
                    peak=std::max(peak,abs(diff));
                    sq+=diff*diff;
                }
                std::cout<<f<<","<<m.name<<","<<q.psnr<<","<<q.maxErr*255<<","<<sqrt(sq/joint.size())<<","<<peak<<"\n";
            }
        }
        return 0;
    }
    // A one-pixel diagonal translation. Compare corresponding content,
    // excluding the entire support near the wrapped source boundaries.
    std::cout<<"scene,frame,method,mean_red,min_red,max_red,step_rms,step_max,curvature_rms\n";
    std::vector<uint8_t> prev[count], cur(W*H*4);
    for(unsigned scene=0;scene<=10;scene++) {
        if(scene==0) {
            auto cb=[queue commandBuffer]; auto e=[cb computeCommandEncoder];
            BlurParams p={W,H,W,H,0,0,0,1,1,0,0,0,0};
            [e setBytes:&p length:sizeof(p) atIndex:0];
            [e setComputePipelineState:gen]; [e setTexture:input atIndex:0];
            [e dispatchThreads:MTLSizeMake(W,H,1) threadsPerThreadgroup:group];
            [e endEncoding]; finish(cb);
        }
        if(scene==1 || scene==2) photo(input,scene==1?@"tokyo_neon.jpg":@"alpine_golden.jpg");
        for(unsigned frame=0;frame<32;++frame) @autoreleasepool {
            generate(0,scene,frame);
            for(unsigned j=0;j<count;++j) {
                run(methods[j],0,true); copyPrivateToShared(queue,dst,out);
                [out getBytes:cur.data() bytesPerRow:W*4 fromRegion:MTLRegionMake2D(0,0,W,H) mipmapLevel:0];
                unsigned lo=255,hi=0,n=0;
                int peak=0;
                double sum=0,sq=0,curvature=0;
                for(unsigned y=304;y<H-304;y++) for(unsigned x=304;x<W-304;x++) {
                    int k=(y*W+x)*4;
                    unsigned red=cur[k];
                    lo=std::min(lo,red); hi=std::max(hi,red); sum+=red; n++;
                    for(int c=0;c<3;++c,k++) {
                        int diff=frame?int(cur[k])-int(prev[j][k+4*W+4]):0;
                        sq+=diff*diff; peak=std::max(peak,abs(diff));
                        for(int stride:{4,int(W*4)}) {
                            int d=cur[k-stride]+cur[k+stride]-2*cur[k];
                            curvature+=d*d;
                        }
                    }
                }
                std::cout<<scene<<","<<frame<<","<<methods[j].name<<","<<sum/n<<","<<lo<<","<<hi<<","
                         <<sqrt(sq/(n*3))<<","<<peak<<","<<sqrt(curvature/(n*6))<<"\n";
                prev[j]=cur;
            }
        }
    }
    return 0;
  }
}
