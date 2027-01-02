from pathlib import Path
p=Path('benchmarks/weave/impeller/Pass.swift')
s=p.read_text().replace('    let onScreen = ProcessInfo.processInfo.environment["HB_ACTION"] == "live"\n','').replace('direct && onScreen ? t.iosurface != nil : t.mipmapLevelCount > 1,','(direct && t.iosurface != nil) || t.mipmapLevelCount > 1,').replace('      stamps.append(Int64(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1000))','      if trace { stamps.append(Int64(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1000)) }')
p.write_text(s)
p=Path('benchmarks/weave/main.dart')
s=p.read_text().replace('ui.Image scene(int index, double t, {bool chip = false}) {','void paintScene(Canvas c,int index, double t, {bool filtered=false}) {')
s=s.replace('  return raster(\n    chip ? width + 1 : width,\n    height,\n    (c) => c.drawRect(bounds, Paint()..shader = shader),\n  );','''  final paint=Paint()..shader=shader;
  if(filtered){
    final s=settings['enginePaint']??sigma;
    paint.imageFilter=ui.ImageFilter.blur(sigmaX:s,sigmaY:s,tileMode:TileMode.clamp);
  }
  c.drawRect(bounds,paint);
}

ui.Image scene(int index, double t, {bool chip = false}) {
  return raster(chip?width+1:width,height,(c)=>paintScene(c,index,t));''')
s=s.replace("ui.Image render(ui.Image src, String m) {","""ui.Image render(ui.Image src, String m,{int? index,double time=0}) {
  if(m=='enginePaint') {
    if(index!=null) return raster(width,height,(c)=>paintScene(c,index,time,filtered:true));
    return raster(src.width,src.height,(c)=>engine(c,src,settings[m]!));
  }""")
s=s.replace('      c.drawImage(src, Offset.zero, Paint());\n    });\n  }\n  final tagged = raster(', '''      if(index==null) {
        c.drawImage(src,Offset.zero,Paint());
      } else {
        paintScene(c,index,time);
      }
    });
  }
  final tagged = index!=null ? scene(index,time,chip:true) : raster(''')
s=s.replace("['engine', 'small'", "['engine', 'enginePaint','small'").replace("render(edge, m)", "render(edge, m,index:-1)").replace("render(source, m)", "render(source, m,index:name.contains('_')?null:index,time:2.5)").replace("render(src, m)", "render(src, m,index:-2,time:t.toDouble())")
s=s.replace("    if (selected == 'chip' && direct) {","    if ((selected == 'chip' && direct) || selected=='enginePaint') {")
s=s[:s.index('      tagPass(canvas);')]+'''      if(selected=='chip') tagPass(canvas);
      paintScene(canvas,index,t,filtered:selected=='enginePaint');
'''+s[s.index('      canvas.restore();',s.index('      tagPass(canvas);')):]
s=s.replace("  if (methods.contains('chip')) await setupPass();","""  if (action=='play' && Platform.isMacOS && sigma==64 && width%32==0 && !methods.contains('chip')) {
    try {
      await setupPass();
      methods.insert(1,'chip');
    } on PlatformException catch(e) {
      debugPrint('On-chip experiment unavailable: $e');
    }
  } else if (methods.contains('chip')) {
    await setupPass();
  }""")
s=s.replace("  await calibrate();","""  await calibrate();
  if(methods.contains('chip') && widths['chip']!=162) {
    throw StateError('WEAVE_FAILED On-chip calibration failed: $widths');
  }""")
p.write_text(s)
p=Path('benchmarks/weave/fine.dart')
s=p.read_text().replace('render(src, m)','render(src, m,index:-1-kind,time:t.toDouble())')
p.write_text(s)
p=Path('benchmarks/weave/pass_report.py')
s=p.read_text().replace('and data["methods"] == METHODS','and data["methods"] in (METHODS, [*METHODS,"enginePaint"])')
s=s.replace('    assert data["sigma"]','    methods=data["methods"]\n    assert data["sigma"]')
s=s.replace('for m in METHODS','for m in methods').replace('    for key in ["scene"', '    methods=runs[0]["methods"]\n    assert all(r["methods"]==methods for r in runs)\n    for key in ["scene"').replace('", *METHODS)', '", *methods)').replace('len(METHODS)', 'len(methods)').replace('def times(b, m):', 'def times(b, m,metric=metric):')
p.write_text(s)
