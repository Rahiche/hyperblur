import MetalKit
struct Case {
  let name: String, v:Version, format:Int
  init(_ name:String,_ v:Version,_ format:Int) {
    self.name=name;self.v=v;self.format=format
  }
  var stackID:Int { v.count + (format>0 ? 10:0) }
}
func study(_ e:Engine,_ folder:URL,_ env:[String:String]) throws {
  var meta="\(e.device.name)\n\(ProcessInfo.processInfo.operatingSystemVersionString)\n"
  #if os(iOS)
  UIDevice.current.isBatteryMonitoringEnabled=true
  #endif
  func save(_ s:String,_ name:String) throws { try s.write(to:folder.appendingPathComponent(name),atomically:true,encoding:.utf8) }
  let cases=[Case("six32",.compact,0), Case("four32",.four,0), Case("six16",.compact,1), Case("four16",.four,1),
             Case("sixCentered",.compact,2), Case("fourCentered",.four,2), Case("sixSampler",.compact,3), Case("fourSampler",.four,3)]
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
    let stacks=try [4:frame.stack(.four),6:frame.stack(.compact),14:Stack(e,spec.w,spec.h,.rgba16Float,4),16:Stack(e,spec.w,spec.h,.rgba16Float,6)]
    func encode(_ c:MTLCommandBuffer,_ test:Case,_ p:Pose,_ full:Bool) throws {
      let stack=stacks[test.stackID]!
      let src=frame.grid
      let a=e.coefficients[test.v]!
      if full {try frame.prepare(c,p)}
      let q=test.v == .four
      let row = test.format>=2 ? (q ? e.sharedFourCenter : e.sharedSixCenter) : (q ? e.shared4 : e.shared6)
      try c.compute(row,[src,stack.horizontal],spec.w,spec.h){$0.setBuffer(a,offset:0,index:0)}
      try c.compute(e.col,[stack.horizontal,stack.fields],spec.w,spec.h,test.v.count){$0.setBuffer(a,offset:0,index:0)}
      if full {
        var pose=p;pose.band.z=spec.scale
        let mix = test.format==3 ? (q ? e.blendFourSampler : e.focusPreciseSampler)
            : test.format==2 ? (q ? e.blendFourCenter : e.focusPreciseCenter) : (q ? e.combine4:e.precise)
        try c.compute(mix,[frame.src,stack.fields,frame.out],spec.width,spec.height){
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
      let six=try capture(cases[0],pose),four=try capture(cases[1],pose)
      for i in 2..<8 {
        let target = i%2==0 ? six:four
        let ref=cases[i%2].name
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
            let stack=stacks[test.stackID]!
            let c=try e.cmd()
            try encode(c,test,pose,full)
            try e.wait(c)
            if i>=0 {
             let temp=stack.horizontal.allocatedSize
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
