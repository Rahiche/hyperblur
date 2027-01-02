import SwiftUI
import AppKit
import UniformTypeIdentifiers
import QuartzCore

let w=1152, h=800, count=w*h*4
let mint=Color(red:0.43,green:0.92,blue:0.81)
let benchmark=Color(red:0.89,green:0.88,blue:0.99)
let canvas=Color(red:0.05,green:0.068,blue:0.092)
let fmt = CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
let space=CGColorSpace(name:CGColorSpace.sRGB)!
func image(_ data:Data) -> CGImage{
 CGImage(width:w,height:h,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:w*4,space:space,bitmapInfo:CGBitmapInfo(rawValue:fmt),provider:CGDataProvider(data:data as CFData)!,decode:nil,shouldInterpolate:true,intent:.defaultIntent)!
}
struct Scene {
 let pixels:Data
 static let width=w+448, height=h+120
 init?(_ url:URL){
  guard let src=CGImageSourceCreateWithURL(url as CFURL,nil),let photo=CGImageSourceCreateThumbnailAtIndex(src,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:5000,kCGImageSourceCreateThumbnailWithTransform:true] as CFDictionary) else{return nil}
  let x=Self.width,y=Self.height
  var data=Data(count:x*y*4)
  data.withUnsafeMutableBytes{ (p:UnsafeMutableRawBufferPointer) in
    let g=CGContext(data:p.baseAddress,width:x,height:y,bitsPerComponent:8,bytesPerRow:x*4,space:space,bitmapInfo:fmt)!
    let scale=max(CGFloat(x)/CGFloat(photo.width),CGFloat(y)/CGFloat(photo.height))
    let a=CGFloat(photo.width)*scale,b=CGFloat(photo.height)*scale
    g.interpolationQuality = .high
    g.draw(photo,in:CGRect(x:(CGFloat(x)-a)/2,y:(CGFloat(y)-b)/2,width:a,height:b))
  }
  pixels=data
 }
 func crop(_ phase:Double) -> Data {
  let x=Int((1+sin(phase))*223.99), y=Int((1+cos(phase*1.7))*59.99)
  var d=Data(count:count)
  d.withUnsafeMutableBytes{(b:UnsafeMutableRawBufferPointer) in
    pixels.withUnsafeBytes{(s:UnsafeRawBufferPointer) in
     for j in 0..<h {memcpy(b.baseAddress!+j*w*4,s.baseAddress!+((j+y)*Self.width+x)*4,w*4)}
    }
  }
  return d
 }
}
final class IJ{
 let process=Process(), rx=Pipe(),tx=Pipe()
 var launched=false
 func launch() throws{
  let dir=Bundle.main.resourceURL!.path
  process.executableURL=URL(fileURLWithPath:"/usr/bin/java")
  process.arguments=["-Djava.awt.headless=true","-XX:ActiveProcessorCount=1","-XX:+UseSerialGC","-Xbatch","-Xms96m","-Xmx384m","-cp",dir+":"+dir+"/ij.jar","Live"]
  process.standardInput=tx;process.standardOutput=rx;process.standardError=FileHandle.nullDevice
  try process.run();launched=true
 }
 func run(_ input:Data,_ s:Int,_ tight:Bool)throws ->(Data,Double){
  if !launched{try launch()}
  guard process.isRunning else{throw CocoaError(.executableNotLoadable)}
  try tx.fileHandleForWriting.write(contentsOf:Data([UInt8(s),tight ? 1:0]))
  try tx.fileHandleForWriting.write(contentsOf:input)
  var data=Data();data.reserveCapacity(count+8)
  while data.count<count+8{
   guard let r=try rx.fileHandleForReading.read(upToCount:count+8-data.count),!r.isEmpty else{throw CocoaError(.fileReadUnknown)}
   data.append(r)
  }
  let t=data.prefix(8).reduce(UInt64(0)){($0<<8)|UInt64($1)}
  return (data.subdata(in:8..<(count+8)),Double(t)/1e6)
 }
 deinit{if process.isRunning {process.terminate()}}
}
final class HB{
 var plan:OpaquePointer?;var previous=0
 func run(_ input:Data,_ s:Int)throws->(Data,Double){
  if s != previous{
   if let p=plan {hyperblur_plan_destroy(p);plan=nil}
   guard hyperblur_plan_create_ex(Int32(w),Int32(h),Double(s),3,&plan)==0 else{throw CocoaError(.fileReadUnknown)}
   previous=s
  }
  var d=Data(count:count);var elapsed=0.0
  let status=d.withUnsafeMutableBytes{(b:UnsafeMutableRawBufferPointer) in
   input.withUnsafeBytes{(a:UnsafeRawBufferPointer) in
    let t=CACurrentMediaTime()
    let v=hyperblur_apply(plan,a.baseAddress!.assumingMemoryBound(to:UInt8.self),w*4,b.baseAddress!.assumingMemoryBound(to:UInt8.self),w*4)
    elapsed=(CACurrentMediaTime()-t)*1000;return v
   }
  }
  guard status==0 else{throw CocoaError(.fileReadUnknown)}
  return (d,elapsed)
 }
 deinit{if let p=plan{hyperblur_plan_destroy(p)}}
}
struct Shot{
 let input:CGImage, output:CGImage, data:Data, ms:Double, phase:Double, version:Int
}
final class Lane:ObservableObject{
 @Published var frame:Shot?
 @Published var median=0.0
 @Published var rate=0.0
 @Published var samples=0
 var busy=false,history=[Double](),times=[Double]()
 func put(_ shot:Shot){
  frame=shot;history.append(shot.ms);if history.count>31{history.removeFirst()}
  let a=history.sorted();median=(a[a.count/2]+a[(a.count-1)/2])/2
  let now=CACurrentMediaTime()
  times.append(now);times.removeAll{now-$0>1.6}
  if let t=times.first,now-t>0.5{rate=Double(times.count-1)/(now-t)}
  samples=history.count
 }
 func reset(){history=[];times=[];median=0;rate=0;samples=0}
}
final class Lab:ObservableObject{
 let left=Lane(),right=Lane(),ij=IJ(),hb=HB()
 @Published var playing=true
 @Published var tight=false
 @Published var sigma=48.0
 @Published var mode=0
 @Published var sceneID=0
 var phase=0.0
 @Published var problem=""
 @Published var diff:CGImage?
 @Published var difference=""
 @Published var speed=1.0
 var scene=Scene(Bundle.main.url(forResource:"tokyo_neon",withExtension:"jpg")!)!
 var timer:Timer?,last=0.0,version=0
 var sample=0
 func start(){
  guard timer==nil else{return}
  if let folder=ProcessInfo.processInfo.environment["BLUR_FIELD_TEST"] {
   func after(_ d:Double, _ closure:@escaping ()->Void){DispatchQueue.main.asyncAfter(deadline:.now()+d,execute:closure)}
   func save(_ name:String){
    guard let view=NSApp.windows.first(where:{$0.title=="Blur Field"})?.contentView,let b=view.bitmapImageRepForCachingDisplay(in:view.bounds) else{return}
    view.cacheDisplay(in:view.bounds,to:b)
    try? b.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:folder+"/"+name+".png"))
    print(name,problem,left.samples,right.samples,left.median,right.median,difference)
   }
   after(5){save("moving");self.toggle()}
   after(6){self.mode=2}
   after(7){save("diff");self.select(1);self.sigma=64;self.tight=true;self.mode=1;self.toggle()}
   after(10){save("blur");NSApp.terminate(nil)}
  }
  last=CACurrentMediaTime()
  timer=Timer(timeInterval:1/60,repeats:true){[weak self] _ in self?.tick()}
  RunLoop.main.add(timer!,forMode:.common)
 }
 func update(){
  version+=1;left.reset();right.reset();diff=nil;difference="";tick()
 }
 func select(_ k:Int){
  let url:URL
  if k==2{
   let panel=NSOpenPanel();panel.allowedContentTypes=[.image];panel.allowsMultipleSelection=false
   guard panel.runModal() == .OK,let p=panel.url else{return};url=p
  }else{url=Bundle.main.url(forResource:k==0 ? "tokyo_neon":"alpine_golden",withExtension:"jpg")!}
  if let s=Scene(url){scene=s;sceneID=k;update()}
 }
 func tick(){
  let now=CACurrentMediaTime()
  if playing{phase+=min(now-last,0.075)*speed*1.9}
  last=now
  if !problem.isEmpty{return}
  for (k,lane) in [left,right].enumerated(){
   if lane.busy || (!playing && lane.frame?.version==version){continue}
   lane.busy=true
   let p=phase,s=Int(sigma),v=version,src=scene,b=tight
   DispatchQueue.global(qos:.userInitiated).async {
    let input=src.crop(p)
    do{
     let (dst,time)=try k==0 ? self.ij.run(input,s,b) : self.hb.run(input,s)
     let snap=Shot(input:image(input),output:image(dst),data:dst,ms:time,phase:p,version:v)
     DispatchQueue.main.async {
      lane.busy=false
      if v==self.version{
       lane.put(snap)
       if !self.playing{self.compare()}
      }
     }
    }catch{DispatchQueue.main.async{lane.busy=false;self.problem="ImageJ needs Java 17 or later. Check /usr/bin/java and relaunch."}}
   }
  }
 }
 func compare(){
  guard let a=left.frame,let b=right.frame,a.version==version,b.version==version,a.phase==b.phase else{return}
  var dst=Data(count:count),peak=0,changed=0
  dst.withUnsafeMutableBytes{ (p:UnsafeMutableRawBufferPointer) in
   a.data.withUnsafeBytes{(l:UnsafeRawBufferPointer) in
    b.data.withUnsafeBytes{(r:UnsafeRawBufferPointer) in
     for i in stride(from:0,to:count,by:4){
      let d=max(abs(Int(l[i])-Int(r[i])),abs(Int(l[i+1])-Int(r[i+1])),abs(Int(l[i+2])-Int(r[i+2])))
      peak=max(peak,d)
      if d>0{changed+=1}
      p[i]=UInt8(min(255,12+d*95));p[i+1]=UInt8(min(255,19+d*205));p[i+2]=UInt8(min(255,26+d*170));p[i+3]=255
     }
    }
   }
  }
  diff=image(dst);difference=String(format:"%.2f%% of pixels differ   ·   peak %d code%@",100*Double(changed)/Double(w*h),peak,peak==1 ? "":"s")
 }
 func toggle(){
  playing.toggle()
  if playing && mode==2{mode=1}
  update()
 }
}
struct Pane:View{
 @ObservedObject var lane:Lane
 let label:String;let color:Color;let mode:Int;let playing:Bool
 var body:some View{
  VStack(spacing:15){
   HStack{Circle().fill(color).frame(width:9,height:9);Text(label).font(.system(size:18,weight:.medium));Spacer()
    if playing && lane.rate>0 {Text(String(format:"%.1f updates/s",lane.rate)).foregroundStyle(color).monospacedDigit()}
   }
   ZStack{
    Color.white.opacity(0.04)
    if let f=lane.frame{
     Image(decorative:f.output,scale:1).resizable()
     if mode==0{
      GeometryReader{g in
       let d=g.size.height*0.81
       let x=g.size.width*0.50,y=g.size.height*0.5
       Image(decorative:f.input,scale:1).resizable().frame(width:g.size.width,height:g.size.height)
        .mask(Circle().frame(width:d,height:d).position(x:x,y:y))
       Circle().stroke(LinearGradient(colors:[.white.opacity(0.9),.white.opacity(0.15),color.opacity(0.65)],startPoint:.topLeading,endPoint:.bottomTrailing),lineWidth:2).frame(width:d,height:d).position(x:x,y:y)
      }
     }
    } else{ProgressView().controlSize(.large);Text("Warming up").offset(y:37)}
   }.aspectRatio(CGFloat(w)/CGFloat(h),contentMode:.fit).clipShape(RoundedRectangle(cornerRadius:18))
   HStack(alignment:.firstTextBaseline,spacing:8){
    Text(lane.median>0 ? String(format:"%.2f",lane.median):"—").font(.system(size:41,weight:.medium,design:.rounded)).monospacedDigit().foregroundStyle(color)
    Text("ms").font(.system(size:19)).foregroundStyle(color)
    Spacer()
    Text(lane.samples>1 ? "Median of \(lane.samples) calls" : "Single filter call").foregroundStyle(.secondary)
   }
  }.frame(maxWidth:.infinity)
 }
}
struct Field:View{
 @StateObject var lab=Lab()
 var body:some View{
  VStack(alignment:.leading,spacing:23){
   HStack{
    VStack(alignment:.leading,spacing:6){
     Text("HYPERBLUR   /   CPU STUDY").tracking(2).foregroundStyle(mint).font(.system(size:11,weight:.semibold))
     Text("Blur Field").font(.system(size:36,weight:.semibold))
    }
    Spacer()
    Button("Tokyo"){lab.select(0)}.tint(lab.sceneID==0 ? mint:.gray)
    Button("Alpine"){lab.select(1)}.tint(lab.sceneID==1 ? mint:.gray)
    Button("Open photo…"){lab.select(2)}
    Divider().frame(height:26)
    Button(action:lab.toggle){Label(lab.playing ? "Pause & align":"Play motion",systemImage:lab.playing ? "pause.fill":"play.fill").frame(width:130)}.buttonStyle(.borderedProminent).tint(mint).foregroundStyle(.black).keyboardShortcut(.space,modifiers:[])
   }.controlSize(.large)
   if !lab.problem.isEmpty{Text(lab.problem).foregroundStyle(.orange)}
   if lab.mode==2{
    HStack(spacing:24){
     if let d=lab.diff{Image(decorative:d,scale:1).resizable().aspectRatio(contentMode:.fit).clipShape(RoundedRectangle(cornerRadius:15))}
     else{ProgressView().frame(maxWidth:.infinity)}
     VStack(alignment:.leading,spacing:14){
      Text("Where they differ").font(.title2)
      Text(lab.difference).foregroundStyle(mint)
      Text("Each colored dot marks a pixel where the two rounded outputs differ. Both filters use the same frozen frame. Neither output is the accuracy reference.").foregroundStyle(.secondary)
     }.frame(width:250)
    }.frame(maxWidth:.infinity,maxHeight:418)
   }else{
    HStack(spacing:24){
     Pane(lane:lab.left,label:lab.tight ? "ImageJ  ·  tight":"ImageJ 1.54p",color:benchmark,mode:lab.mode,playing:lab.playing)
     Pane(lane:lab.right,label:"HyperBlur Precise",color:mint,mode:lab.mode,playing:lab.playing)
    }
   }
   HStack(spacing:17){
    Text("σ  \(Int(lab.sigma)) px").font(.system(size:16,weight:.medium)).monospacedDigit().frame(width:82,alignment:.leading)
    Slider(value:Binding(get:{lab.sigma},set:{lab.sigma=$0.rounded()}),in:16...96).tint(mint).onChange(of:lab.sigma){lab.update()}
    Picker("View",selection:$lab.mode){Text("Lens").tag(0);Text("Full blur").tag(1);Text("Differences").tag(2)}.labelsHidden().pickerStyle(.segmented).frame(width:275).onChange(of:lab.mode){_,v in if v==2 && lab.playing{lab.toggle()}}
    Picker("Pan speed",selection:$lab.speed){Text("1× pan").tag(1.0);Text("2× pan").tag(2.0)}.labelsHidden().frame(width:92)
    Toggle("Tight ImageJ",isOn:$lab.tight).onChange(of:lab.tight){lab.update()}
   }.padding(17).background(.white.opacity(0.056),in:RoundedRectangle(cornerRadius:14))
   VStack(alignment:.leading,spacing:5){
    Text(lab.playing ? "Two independent render loops follow the same pan. Press Space to freeze both on one crop." : "Both views use one aligned crop. Try Differences to locate byte changes, or press Space to resume.")
    Text("1152 × 800   ·   One thread each   ·   Filter ms exclude transfer and display   ·   The lens reveals the original inside the circle.").foregroundStyle(.secondary)
   }.font(.system(size:13))
  }.padding(30).frame(minWidth:990,minHeight:695).frame(maxWidth:.infinity,maxHeight:.infinity).background(canvas).preferredColorScheme(.dark).onAppear{lab.start();NSApp.activate(ignoringOtherApps:true)}
 }
}
@main struct FieldApp:App {
 var body:some SwiftUI.Scene{Window("Blur Field",id:"field"){Field()}.defaultSize(width:1150,height:740).windowResizability(.contentMinSize)}
}
