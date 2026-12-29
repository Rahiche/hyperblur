// Offline renderer. Usage: render width scene layout frames left middle right
// Writes RGBA8 to stdout. See record.py for the scene and method manifest.
#define HYPERBLUR_RENDER_LIBRARY
#include "../metal/verify_final.mm"

int main(int argc, char **argv) {
    if (argc != 8) return 2;
    @autoreleasepool {
        const uint32_t W=atoi(argv[1]), H=W*9/16;
        const int scene=atoi(argv[2]),layout=atoi(argv[3]),frames=atoi(argv[4]);
        const int methods[]={atoi(argv[5]),atoi(argv[6]),atoi(argv[7])};
        if ((W!=1920 && W!=3840) || frames<=0) return 2;
        id<MTLDevice> dev=MTLCreateSystemDefaultDevice();
        auto queue=[dev newCommandQueue];
        NSError *error=nil;
        auto lib=[dev newLibraryWithURL:[NSURL fileURLWithPath:@"render.metallib"] error:&error];
        if (!lib) { NSLog(@"%@",error); return 3; }
        auto kernel=[&](NSString* name){
            NSError *err=nil;
            auto ps=[dev newComputePipelineStateWithFunction:[lib newFunctionWithName:name] error:&err];
            if (!ps) { NSLog(@"%@ %@",name,err); exit(4); }
            return ps;
        };
        auto gen=kernel(@"generate_test_image"), sceneFrame=kernel(@"scene_frame"), compose=kernel(@"compose_frame");
        auto coverage=kernel(@"coverage32"), ring=kernel(@"hyperblur_direct_down_32x_bnrc");
        auto dense=kernel(@"hyperblur_direct_down_32x_simd");
        auto coarse=kernel(@"coarse_fused_residual_gaussian");
        auto cubic=kernel(@"cubic_bspline_upsample"), guarded=kernel(@"cubic_guarded32");
        auto mps=[[MPSImageGaussianBlur alloc] initWithDevice:dev sigma:64];
        mps.edgeMode=MPSImageEdgeModeClamp;
        constexpr auto format=MTLPixelFormatRGBA8Unorm;
        auto src=makeTex(dev,W,H,format);
        auto out=makeTex(dev,W,H,format,true);
        auto photo=makeTex(dev,1,1,format,true);
        if(scene<=1) {
            NSString *file=scene==0?@"tokyo_neon.jpg":@"alpine_golden.jpg";
            auto path=[@"../../apps/flutter_demo/assets/images" stringByAppendingPathComponent:file];
            auto imageSource=CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], nullptr);
            if(!imageSource) return 5;
            auto img=CGImageSourceCreateImageAtIndex(imageSource,0,nullptr);
            size_t w=CGImageGetWidth(img),h=CGImageGetHeight(img);
            auto cs=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
            std::vector<uint8_t> raw(w*h*4);
            auto ctx=CGBitmapContextCreate(raw.data(),w,h,8,w*4,cs,kCGBitmapByteOrder32Big|kCGImageAlphaPremultipliedLast);
            CGContextDrawImage(ctx,CGRectMake(0,0,w,h),img);
            photo=makeTex(dev,w,h,format,true);
            [photo replaceRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:0 withBytes:raw.data() bytesPerRow:w*4];
            CGContextRelease(ctx); CGColorSpaceRelease(cs); CGImageRelease(img); CFRelease(imageSource);
        }
        id<MTLTexture> result[3], reduced[2], field[2];
        for(int i=0;i<3;i++) result[i]=methods[i]?makeTex(dev,W,H,format):src;
        const uint32_t cols=(W+31)/32,rows=(H+31)/32;
        for(int i=0;i<2;i++) {
            reduced[i]=makeTex(dev,cols+i*4,rows+i*4,format);
            field[i]=makeTex(dev,cols+i*4,rows+i*4,format);
        }
        int pairs;
        auto sr=sqrt(4.-5./12+1./(12*32*32));
        auto normal=makeBilinearGaussian(sr,pairs);
        auto matched=makeBilinearGaussian(sr,pairs,true);
        const auto group=MTLSizeMake(16,16,1), full=MTLSizeMake(W,H,1);
        std::vector<uint8_t> pixels(W*H*4);
        for(int frame=0;frame<frames;frame++) @autoreleasepool {
            int demo[]={scene,layout,frame,frames};
            auto cb=[queue commandBuffer];
            auto e=[cb computeCommandEncoder];
            if(scene>=4 && scene<=9) {
                uint32_t phase=scene==9?uint32_t(round(1.-cos(2*M_PI*frame/frames))):uint32_t(frame*32/frames);
                BlurParams p={W,H,W,H,0,0,0,1,0,float(frame)*1.5f,float(frame)*.55f,phase,uint32_t(scene-4)};
                [e setComputePipelineState:gen]; [e setBytes:&p length:sizeof(p) atIndex:0];
                [e setTexture:src atIndex:0];
            } else {
                [e setComputePipelineState:sceneFrame]; [e setBytes:demo length:sizeof(demo) atIndex:0];
                [e setTexture:photo atIndex:0]; [e setTexture:src atIndex:1];
            }
            [e dispatchThreads:full threadsPerThreadgroup:group]; [e endEncoding];
            for(int j=0;j<3;++j) {
                const int m=methods[j];
                if(!m) continue;
                if(m==4) {
                    [mps encodeToCommandBuffer:cb sourceTexture:src destinationTexture:result[j]];
                    continue;
                }
                // 1 guarded complementary, 2 guarded dense, 3 guarded ring4,
                // 5 matched with tile clamping, 6 ordinary unguarded,
                // 7 guarded bit reversal, 8 guarded regular 16, 9 guarded IGN.
                int g=(m==5 || m==6)?0:1;
                const auto cw=cols+g*4,ch=rows+g*4;
                const uint32_t variant=m==3?5:m==7?2:m==8?3:m==9?1:0;
                BlurParams p={W,H,cw,ch,64,float(sr),pairs,32,g?-2.f:0.f,0,0,0,variant};
                auto& taps=m==6?normal:matched;
                e=[cb computeCommandEncoder];
                [e setBytes:&p length:sizeof(p) atIndex:0];
                [e setComputePipelineState:m==2?dense:m==3?ring:coverage];
                [e setTexture:src atIndex:0]; [e setTexture:reduced[g] atIndex:1];
                if(m==2) [e dispatchThreadgroups:MTLSizeMake(cw,ch,1) threadsPerThreadgroup:MTLSizeMake(32,1,1)];
                else [e dispatchThreads:MTLSizeMake(cw,ch,1) threadsPerThreadgroup:group];
                [e setComputePipelineState:coarse];
                [e setBytes:taps.data() length:taps.size()*sizeof(Float2) atIndex:1];
                [e setTexture:reduced[g] atIndex:0]; [e setTexture:field[g] atIndex:1];
                [e dispatchThreadgroups:MTLSizeMake((cw+15)/16,(ch+15)/16,1) threadsPerThreadgroup:group];
                [e setComputePipelineState:g?guarded:cubic];
                [e setTexture:field[g] atIndex:0]; [e setTexture:result[j] atIndex:1];
                [e dispatchThreads:full threadsPerThreadgroup:group];
                [e endEncoding];
            }
            e=[cb computeCommandEncoder];
            [e setComputePipelineState:compose]; [e setBytes:demo length:sizeof(demo) atIndex:0];
            [e setTexture:src atIndex:0];
            for(int j=0;j<3;j++) [e setTexture:result[j] atIndex:j+1];
            [e setTexture:out atIndex:4]; [e dispatchThreads:full threadsPerThreadgroup:group]; [e endEncoding];
            [cb commit]; [cb waitUntilCompleted];
            if(cb.status!=MTLCommandBufferStatusCompleted){ NSLog(@"%@",cb.error); return 6; }
            [out getBytes:pixels.data() bytesPerRow:W*4 fromRegion:MTLRegionMake2D(0,0,W,H) mipmapLevel:0];
            if(fwrite(pixels.data(),1,pixels.size(),stdout)!=pixels.size()) return 7;
        }
    }
    return 0;
}
