import MetalKit
struct Case {
  let name: String, v:Version, local:Bool, share:Bool
  init(_ name:String,_ v:Version,local:Bool=false,share:Bool=false) {
    self.name=name;self.v=v;self.local=local;self.share=share
  }
}
func study(_ e:Engine,_ folder:URL,_ env:[String:String]) throws {
  var meta="\(e.device.name)\n\(ProcessInfo.processInfo.operatingSystemVersionString)\n"
  #if os(iOS)
  UIDevice.current.isBatteryMonitoringEnabled=true
  #endif
  func save(_ s:String,_ name:String) throws { try s.write(to:folder.appendingPathComponent(name),atomically:true,encoding:.utf8) }
  let cases=[Case("seven12",.baseline),Case("sevenShared",.baseline,share:true),Case("sixShared",.compact,share:true),Case("six13",.compact),Case("four",.four),Case("fourShared",.four,share:true),Case("fourTile",.four,local:true),Case("sixTile",.compact,local:true)]
  let reverse=env["REVERSE"]=="1"
  let rounds=Int(env["ROUNDS"] ?? "40")!
  let widths=(env["GRIDS"] ?? "480,1040,1200").split(separator:",").map{Int($0)!}
  let out=Int(env["OUT"] ?? "1920")!
  var data="grid,width,stage,round,slot,mode,start,end,thermal,stackBytes,scratchBytes,lutBytes\n"
  var check="grid,pose,mode,reference,changed,max,total,count\n"
  for g in widths {
   try autoreleasepool {
    let spec=Setting(w:g,width:out)
    let frame=try Frame(e,spec)
    let stacks=try [4:frame.stack(.four),6:frame.stack(.compact),7:frame.stack(.baseline)]
    func encode(_ c:MTLCommandBuffer,_ test:Case,_ p:Pose,_ full:Bool) throws {
      let stack=stacks[test.v.count]!
      let src=frame.grid
      let a=e.coefficients[test.v]!
      if full {try frame.prepare(c,p)}
      if test.local {
        guard let z=c.makeComputeCommandEncoder() else {throw LabError.resource}
        z.setComputePipelineState(e.tiled)
        z.setBuffer(a,offset:0,index:0);z.setTexture(src,index:0);z.setTexture(stack.fields,index:1)
        z.dispatchThreadgroups(MTLSize(width:(spec.w+15)/16,height:(spec.h+15)/16,depth:test.v.count),threadsPerThreadgroup:MTLSize(width:16,height:16,depth:1))
        z.endEncoding()
      } else if test.share {
        let row = test.v.count==4 ? e.shared4 : test.v.count==6 ? e.shared6:e.shared7
        try c.compute(row,[src,stack.horizontal],spec.w,spec.h){$0.setBuffer(a,offset:0,index:0)}
        try c.compute(e.col,[stack.horizontal,stack.fields],spec.w,spec.h,test.v.count){$0.setBuffer(a,offset:0,index:0)}
      } else { try stack.build(e,c,src,test.v) }
      if full {
        var pose=p;pose.band.z=spec.scale
        let q=test.v == .four
        try c.compute(q ? e.combine4:e.precise,[frame.src,stack.fields,frame.out],spec.width,spec.height){
          $0.setBuffer(q ? e.lookup:a,offset:0,index:0)
          $0.setBytes(&pose,length: MemoryLayout<Pose>.stride,index:1)
        }
      }
    }
    func capture(_ test:Case,_ pose:Pose)throws->[UInt8]{
      let c=try e.cmd()
      try encode(c,test,pose,true)
      let len=spec.width*spec.height*4
      guard let buf=e.device.makeBuffer(length:len,options:.storageModeShared),let blit=c.makeBlitCommandEncoder() else {throw LabError.resource}
      blit.copy(from:frame.out,sourceSlice:0,sourceLevel:0,sourceOrigin:MTLOrigin(x:0,y:0,z:0),sourceSize:MTLSize(width:spec.width,height:spec.height,depth:1),to:buf,destinationOffset:0,destinationBytesPerRow:spec.width*4,destinationBytesPerImage:len)
      blit.endEncoding();try e.wait(c)
      return Array(UnsafeBufferPointer(start:buf.contents().assumingMemoryBound(to:UInt8.self),count:len))
    }
    for t in [0.2,1.95] {
      let pose=Pose(t)
      let six=try capture(cases[3],pose),four=try capture(cases[4],pose)
      for i in [0,1,2,4,5,6,7] {
        let target = i==1 ? try capture(cases[0],pose) : (i==5 || i==6) ? four:six
        let ref=i==1 ? "seven12" : (i==5 || i==6) ? "four":"six13"
        let a=try capture(cases[i],pose)
        var changed=0,peak=0,sum=0
        for j in a.indices where j%4 != 3 {
          let diff=abs(Int(a[j])-Int(target[j]))
          if diff>0 { changed+=1; peak=max(peak,diff);sum+=diff }
        }
        check+="\(g),\(t),\(cases[i].name),\(ref),\(changed),\(peak),\(sum),\(a.count/4*3)\n"
      }
    }
    try save(check,"checks.csv")
    for stage in (reverse ? ["full","build"]:["build","full"]) {
      let full=stage=="full"
      for i in -8..<rounds {
        let pose=Pose(Double(i)*0.141)
        if !full {let prepare=try e.cmd(); try frame.prepare(prepare,pose);try e.wait(prepare)}
        for slot in cases.indices {
          try autoreleasepool {
            let t=reverse ? cases.count-1-slot:slot
            // Balanced Williams order, with an extra reversal on the second launch.
            let off=t%2==0 ? -t/2:(t+1)/2
            let test=cases[(off+i+cases.count*3)%cases.count]
            let stack=stacks[test.v.count]!
            let c=try e.cmd()
            try encode(c,test,pose,full)
            try e.wait(c)
            if i>=0 {
             let temp=test.local ? 0:stack.horizontal.allocatedSize
             let lut=test.v == .four ? e.lookup.length:0
             let heat=ProcessInfo.processInfo.thermalState.rawValue
             data+="\(g),\(out),\(stage),\(i),\(slot),\(test.name),\(c.gpuStartTime),\(c.gpuEndTime),\(heat),\(stack.fields.allocatedSize),\(temp),\(lut)\n"
            }
          }
        }
      }
      try save(data,"timings.csv")
    }
    #if os(iOS)
    meta+="\(g) battery=\(UIDevice.current.batteryLevel) heat=\(ProcessInfo.processInfo.thermalState.rawValue)\n"
    #endif
    try save(meta,"meta.txt")
   }
  }
  try save("complete","done.txt")
}
