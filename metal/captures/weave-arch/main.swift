import Foundation
let w=3840,h=2160
let shader=try String(contentsOfFile:"benchmarks/weave/architecture/tiles.metal",encoding:.utf8)
let test=try AppleTiles(width:w,height:h,source:shader)
print(test.gpu.name)
try test.upload(Data((0..<w*h*4).map{UInt8(($0*11+($0>>9))%256)}))
let methods=["gather","linearGroup","pyramid","onTile","manyOnTile","tileStore","inlineLinear"]
var gt=Data()
for m in methods {
 _=try test.draw(m,.zero)
 let bytes=test.pixels(test.output)
 if m=="gather"{gt=bytes}
 let diff=zip(gt,bytes).map{abs(Int($0)-Int($1))}
 print(m,diff.max()!,Double(diff.reduce(0,+))/Double(diff.count))
}
var times=[String:[Double]]()
for i in -4..<20{
 for m in methods.shuffled(){
 let t=try test.draw(m,SIMD2(UInt32(i+4),0),batch:5)
 if i>=0{times[m,default:[]].append(t)}
 }
}
for m in methods{print(m,times[m]!.sorted()[10])}
