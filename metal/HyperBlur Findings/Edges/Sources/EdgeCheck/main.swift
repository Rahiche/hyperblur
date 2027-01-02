import Foundation
import MetalPerformanceShaders
import HyperBlurMetal

let device = MTLCreateSystemDefaultDevice()!
let filter = try HyperBlur(device: device)
let queue = device.makeCommandQueue()!
let w = 1920, h = 1080
let d = MTLTextureDescriptor.texture2DDescriptor(
  pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
d.storageMode = .shared
d.usage = [.shaderRead,.shaderWrite]
let src = device.makeTexture(descriptor:d)!
let targets = [device.makeTexture(descriptor:d)!,device.makeTexture(descriptor:d)!]
var line = [SIMD4<UInt8>](repeating:.zero,count:w)
let requested = CommandLine.arguments.dropFirst().compactMap{Int($0)}
let levels = Set(requested + [1,4,5,6,7,8,9,10,40,42,44]).sorted()
let all = levels.map { count in
  (0..<count).map { i in count == 1 ? Float(32) : 16 + Float(i)*64/Float(count-1) }
}
let strengths = Set(all.flatMap{$0}).sorted()
print("axis,offset,strength,hyper_px,mps_px,percent_difference,hyper_midpoint_error,mps_midpoint_error")
for vertical in [false,true] {
  for offset in [0,7,15,23] {
    let n = vertical ? h : w
    let cut = n/2+offset
    let black = SIMD4<UInt8>(0,0,0,255), white = SIMD4<UInt8>(repeating:255)
    var data = [SIMD4<UInt8>](repeating:black,count:w*h)
    for y in 0..<h {
      for x in 0..<w where (vertical ? y : x) >= cut {
        data[y*w+x] = white
      }
    }
    data.withUnsafeBytes { src.replace(region:MTLRegionMake2D(0,0,w,h), mipmapLevel:0,
                                       withBytes:$0.baseAddress!,bytesPerRow:4*w) }
    for s in strengths {
      try autoreleasepool {
        let a = try filter.plan(width:w,height:h,strength:s)
        let b = MPSImageGaussianBlur(device:device,sigma:s)
        b.edgeMode = .clamp
        let buffer = queue.makeCommandBuffer()!
        try a.encode(buffer,from:src,to:targets[0])
        b.encode(commandBuffer:buffer,sourceTexture:src,destinationTexture:targets[1])
        buffer.commit()
        buffer.waitUntilCompleted()
        precondition(buffer.status == .completed)
        let area = vertical ? MTLRegionMake2D(w/2,0,1,h) : MTLRegionMake2D(0,h/2,w,1)
        let v = targets.map { t -> (Double, Double) in
          line.withUnsafeMutableBytes { t.getBytes($0.baseAddress!, bytesPerRow: vertical ? 4 : 4*w,
                                                    from:area,mipmapLevel:0) }
          let values = line.prefix(n).map{Double($0.x)}
          precondition(values.first==0 && values.last==255)
          func crossing(_ x: Double) -> Double {
            let i=values.firstIndex{$0>=x}!
            return Double(i)-0.5+(x-values[i-1])/(values[i]-values[i-1])
          }
          return (crossing(229.5)-crossing(25.5),crossing(127.5)-Double(cut))
        }
        let delta = (v[0].0/v[1].0-1)*100
        print("\(vertical ? "y":"x"),\(offset),\(s),\(v[0].0),\(v[1].0),\(delta),\(v[0].1),\(v[1].1)")
      }
    }
  }
}
