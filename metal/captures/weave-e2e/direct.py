from pathlib import Path
p=Path('benchmarks/weave/impeller/Pass.swift')
s=p.read_text().replace('private let stripeCount','private let direct = ProcessInfo.processInfo.environment["HB_DIRECT"]=="1"\nprivate let stripeCount')
s=s.replace('let tile: MTLRenderPipelineState','let tile, expand: MTLRenderPipelineState').replace('width = target.width - 1','width = target.width - (direct ? 0 : 1)').replace('    pair = try device','''    let draw=MTLRenderPipelineDescriptor()
    draw.vertexFunction=library.makeFunction(name:"cover")
    draw.fragmentFunction=library.makeFunction(name:"expandKnots")
    draw.colorAttachments[0].pixelFormat=target.pixelFormat
    expand=try device.makeRenderPipelineState(descriptor:draw)
    pair = try device''')
s=s.replace('MTLSize(width: 8, height: 4 * stripeCount, depth: 1)','MTLSize(width: 16, height: 2 * stripeCount, depth: 1)')
s=s.replace('    let blit = buffer.makeBlitCommandEncoder()!', '''    if direct {
      let draw=MTLRenderPassDescriptor()
      draw.colorAttachments[0].texture=target
      draw.colorAttachments[0].loadAction = .dontCare
      draw.colorAttachments[0].storeAction = .store
      let e=buffer.makeRenderCommandEncoder(descriptor:draw)!
      e.setRenderPipelineState(expand)
      e.setFragmentTexture(knots,index:0)
      e.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3)
      e.endEncoding()
      return
    }
    let blit = buffer.makeBlitCommandEncoder()!''')
s=s.replace('    let pass: WeavePass, buffer:', '    var tagged = !direct\n    let pass: WeavePass, buffer:')
s=s.replace('"groups": stripeCount','"direct":direct,"groups": stripeCount')
s=s.replace('    let end = #selector', '''    if direct {
      // An opaque Flutter paint hides this small marker image. Only the
      // encoder that saw the marker is allowed to replace the MSAA resolve.
      let bind = #selector(MTLRenderCommandEncoder.setFragmentTexture(_:index:))
      let bindMethod=class_getInstanceMethod(encClass,bind)!
      typealias Bind = @convention(c) (AnyObject,Selector,MTLTexture?,Int)->Void
      let original=unsafeBitCast(method_getImplementation(bindMethod),to:Bind.self)
      let replace:@convention(block) (AnyObject,MTLTexture?,Int)->Void = { [self] obj,t,i in
        if t?.width==17 && t?.height==13 {
          (objc_getAssociatedObject(obj,&passKey) as? Pending)?.tagged=true
        }
        original(obj,bind,t,i)
      }
      class_replaceMethod(encClass,bind,imp_implementationWithBlock(replace),method_getTypeEncoding(bindMethod))
    }
    let end = #selector''')
s=s.replace('      stage.pass.reduce(obj as! MTLRenderCommandEncoder)','''      let e=obj as! MTLRenderCommandEncoder
      if direct {
        e.setColorStoreAction(stage.tagged ? .dontCare : .multisampleResolve,index:0)
        if !stage.tagged {finish(obj,end);return}
      }
      stage.pass.reduce(e)''')
s=s.replace('    let replacement: @convention(block)', '''    let onScreen=ProcessInfo.processInfo.environment["HB_ACTION"]=="live"
    let replacement: @convention(block)''')
s=s.replace('if trace, let surface = (a.resolveTexture ?? a.texture)?.iosurface','if trace, let surface = a.resolveTexture?.iosurface')
s=s.replace('guard let t = a.resolveTexture, t.mipmapLevelCount > 1,\n        t.width == width + 1 && t.height == width * 9 / 16 || t.width == 1377 && t.height == 768,','''let marker=direct ? 0 : 1
      guard let t = a.resolveTexture, (direct && onScreen ? t.iosurface != nil : t.mipmapLevelCount > 1),
        t.width == width + marker && t.height == width * 9 / 16 || t.width == 1376+marker && t.height == 768,''')
s=s.replace('      desc.colorAttachments[0].resolveTexture = nil\n      desc.colorAttachments[0].storeAction = .dontCare','''      if direct {
        desc.colorAttachments[0].storeAction = .unknown
      } else {
        desc.colorAttachments[0].resolveTexture = nil
        desc.colorAttachments[0].storeAction = .dontCare
      }''')
s=s.replace('      objc_setAssociatedObject(\n        t, &mipKey, NSNumber(value: true), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)','''      if !direct {
        objc_setAssociatedObject(
          t, &mipKey, NSNumber(value: true), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
      }''')
p.write_text(s)
p=Path('benchmarks/weave/run.py')
s=p.read_text().replace('        HB_GROUPS=str(args.groups),','        HB_GROUPS=str(args.groups),\n        HB_DIRECT=str(int(args.direct)),').replace('    p.add_argument("--groups",','    p.add_argument("--direct", action="store_true")\n    p.add_argument("--groups",')
s=s.replace('    if (args.paired or args.resident', '''    if args.direct and (args.action not in ("live", "quality", "fine") or "chip" not in args.methods.split(",")):
        p.error("Use --direct for live, quality or fine with chip in --methods")
    if (args.paired or args.resident''')
p.write_text(s)
p=Path('benchmarks/weave/impeller/pass.dart')
s=p.read_text().replace("String? _passDevice;", """String? _passDevice;
final direct = env['HB_DIRECT']=='1';
late final ui.Image _marker;
void tagPass(Canvas canvas) => canvas.drawImage(_marker, Offset.zero, Paint());""")
s=s.replace("  _passDevice = await", """  if(direct) {
    _marker=raster(17,13,(c)=>c.drawColor(const Color(0xfffc00fc),BlendMode.src));
  }
  _passDevice = await""")
p.write_text(s)
p=Path('benchmarks/weave/main.dart')
s=p.read_text().replace('  final tagged = raster(', '''  if(direct){
    return raster(src.width,src.height,(c){
      tagPass(c);
      c.drawImage(src,Offset.zero,Paint());
    });
  }
  final tagged = raster(''')
s=s.replace('    final src = resident','''    if(selected=='chip' && direct) {
      canvas.save();
      canvas.scale(size.width/width,size.height/height);
      tagPass(canvas);
      scenes..setFloat(0,bounds.width)..setFloat(1,bounds.height)..setFloat(2,t)..setFloat(3,index.toDouble());
      canvas.drawRect(bounds,Paint()..shader=scenes);
      canvas.restore();
      return;
    }
    final src = resident''')
p.write_text(s)
