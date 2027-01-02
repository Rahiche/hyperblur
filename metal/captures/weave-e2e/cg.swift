import Cocoa
import IOSurface
import Metal
import QuartzCore

func cropGrid(_ w:Int, _ h:Int) -> CGRect {
  CGRect(x:0.5/CGFloat(w), y:0.5/CGFloat(h), width:1.0/32, height:1.0/32)
}

func compose(_ knots:MTLTexture, _ w:Int, _ h:Int) -> Data {
  let gpu=knots.device
  let surface=IOSurfaceCreate([kIOSurfaceWidth:w,kIOSurfaceHeight:h,kIOSurfaceBytesPerElement:4,kIOSurfacePixelFormat:0x42475241] as CFDictionary)!
  let desc=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:w,height:h,mipmapped:false)
  desc.storageMode = .shared
  desc.usage = [.shaderRead,.renderTarget,.shaderWrite]
  let src=gpu.makeTexture(descriptor:desc,iosurface:surface,plane:0)!
  let dst=gpu.makeTexture(descriptor:desc)!
  let queue=gpu.makeCommandQueue()!
  let cb=queue.makeCommandBuffer()!
  let e=cb.makeBlitCommandEncoder()!
  e.copy(from:knots,sourceSlice:0,sourceLevel:0,sourceOrigin:.init(),sourceSize:MTLSize(width:knots.width,height:knots.height,depth:1),to:src,destinationSlice:0,destinationLevel:0,destinationOrigin:.init())
  e.endEncoding()
  cb.commit()
  cb.waitUntilCompleted()
  let space=CGColorSpace(name:CGColorSpace.sRGB)!
  let ca=CARenderer(mtlTexture:dst,options:[kCARendererMetalCommandQueue:queue,kCARendererColorSpace:space])
  let layer=CALayer()
  CATransaction.begin()
  CATransaction.setDisableActions(true)
  layer.frame=CGRect(x:0,y:0,width:w,height:h)
  IOSurfaceLock(surface,.readOnly,nil)
  let ctx=CGContext(data:IOSurfaceGetBaseAddress(surface),width:w,height:h,bitsPerComponent:8,bytesPerRow:IOSurfaceGetBytesPerRow(surface),space:space,bitmapInfo:CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)!
  layer.contents=ctx.makeImage()
  IOSurfaceUnlock(surface,.readOnly,nil)
  layer.contentsRect=cropGrid(w,h)
  layer.magnificationFilter = .linear
  let root=CALayer()
  root.frame=layer.bounds
  root.backgroundColor=CGColor(red:1,green:0,blue:0,alpha:1)
  root.addSublayer(layer)
  ca.layer=root
  ca.bounds=layer.bounds
  CATransaction.commit()
  CATransaction.flush()
  ca.beginFrame(atTime:CACurrentMediaTime(),timeStamp:nil)
  ca.addUpdate(ca.bounds)
  ca.render()
  ca.endFrame()
  let fence=queue.makeCommandBuffer()!
  fence.commit()
  fence.waitUntilCompleted()
  var bytes=Data(count:4*w*h)
  bytes.withUnsafeMutableBytes {
    dst.getBytes($0.baseAddress!,bytesPerRow:4*w,from:MTLRegionMake2D(0,0,w,h),mipmapLevel:0)
  }
  ca.layer=nil
  return bytes
}

let _=NSApplication.shared
let w=3840,h=2160
let gpu=MTLCreateSystemDefaultDevice()!
let desc=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:128,height:72,mipmapped:false)
desc.storageMode = .shared
let tex=gpu.makeTexture(descriptor:desc)!
var test=[UInt8]()
for y in 0..<72 {
  for x in 0..<128 {
    test += [UInt8(2*x),UInt8(3*y),UInt8(255*(x%2)),255]
  }
}
tex.replace(region:MTLRegionMake2D(0,0,128,72),mipmapLevel:0,withBytes:test,bytesPerRow:512)
let r=compose(tex,w,h)
for i in [0,1,15,16,30,31,32,33,64,320,1024,2000,2159] {print(i,Array(r[4*i*(w+1)..<(4*i*(w+1)+4)]))}
