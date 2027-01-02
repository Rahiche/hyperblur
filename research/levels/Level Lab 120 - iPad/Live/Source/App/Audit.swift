import MetalKit
let tableCSV = """
4194304,0,0,0
3880963,403662,-107761,17440
3583655,773255,-193218,30612
3286348,1142855,-278687,43788
2989040,1512448,-364144,56960
2691733,1882048,-449613,70136
2394425,2251641,-535070,83308
2097108,2621248,-620532,96480
1799800,2990841,-705989,109652
1502493,3360441,-791458,122828
1205185,3730034,-876915,136000
907878,4099634,-962384,149176
754560,4153373,-833025,119396
620672,4189892,-711956,95696
489619,4245486,-623777,82976
372671,4274767,-521346,68212
267822,4283713,-409971,52740
174150,4274186,-290792,36760
90788,4247971,-164931,20476
16935,4206699,-33398,4068
-66919,4207378,53845,0
-149012,4213762,129674,-120
-223906,4208939,209515,-244
-291943,4193441,293178,-372
-353439,4167751,380500,-508
-408673,4132303,471326,-652
-457895,4087503,565492,-796
-501341,4033701,662892,-948
-539217,3971226,763399,-1104
-571713,3900365,866920,-1268
-599007,3821412,973331,-1432
-621244,3734584,1082564,-1600
-638587,3640126,1194541,-1776
-651170,3538255,1309175,-1956
-659101,3429139,1426406,-2140
-662505,3312981,1546152,-2324
-661483,3189921,1668382,-2516
-656141,3060141,1793012,-2708
-646562,2923753,1920021,-2908
-632825,2780897,2049340,-3108
-615030,2631720,2180926,-3312
-593241,2476313,2314756,-3524
-567518,2314795,2450759,-3732
-537945,2147271,2588926,-3948
-504584,1973846,2729210,-4168
-467488,1794611,2871569,-4388
-426712,1609643,3015985,-4612
-382329,1419047,3162430,-4844
-334372,1222900,3310848,-5072
-282439,1020551,3461500,-5308
-227428,813414,3613862,-5544
-169637,601944,3767781,-5784
-107932,384377,3923887,-6028
-42907,161637,4081850,-6276
2197,-11207,4200998,2316
23198,-116382,4262472,25016
43947,-218470,4319851,48976
64425,-317450,4373137,74192
84392,-412538,4421594,100856
103757,-503524,4465071,129000
122593,-590744,4503935,158520
140841,-674149,4538216,189396
158496,-753774,4567974,221608
175519,-829584,4593225,255144
191895,-901607,4614036,289980
207610,-969864,4630462,326096
222632,-1034348,4642548,363472
236964,-1095115,4650371,402084
250593,-1152179,4653974,441916
263512,-1205589,4653441,482940
275706,-1255373,4648839,525132
287179,-1301580,4640233,568472
297924,-1344259,4627707,612932
307936,-1383445,4611321,658492
317226,-1419215,4591169,705124
325798,-1451618,4567316,752808
333635,-1480696,4539853,801512
340880,-1506988,4509324,851088
348835,-1535548,4480897,900120
356159,-1561287,4449420,950012
362860,-1584226,4414910,1000760
368922,-1604400,4377446,1052336
374520,-1622201,4337301,1104684
379789,-1637993,4294776,1157732
384427,-1651118,4249427,1211568
388449,-1661625,4201300,1266180
391841,-1669535,4150450,1321548
394621,-1674876,4096887,1377672
396764,-1677669,4040685,1434524
398297,-1677956,3981859,1492104
399197,-1675744,3920459,1550392
399490,-1671082,3856512,1609384
399153,-1663977,3790068,1669060
398202,-1654471,3721161,1729412
396634,-1642585,3649827,1790428
394456,-1628347,3576095,1852100
391664,-1611785,3500013,1914412
388265,-1592927,3421610,1977356
384257,-1571787,3340910,2040924
379655,-1548414,3257959,2105104
374448,-1522808,3172776,2169888
368651,-1495018,3085407,2235264
362252,-1465051,2995883,2301220
355269,-1432935,2904214,2367756
347697,-1398705,2810460,2434852
339545,-1362375,2714626,2502508
330809,-1323973,2616760,2570708
321506,-1283534,2516884,2639448
311625,-1241058,2415017,2708720
301172,-1196580,2311200,2778512
290165,-1150128,2205443,2848824
278590,-1101723,2097801,2919636
266467,-1051379,1988260,2990956
253781,-999124,1876887,3062760
240551,-944979,1763680,3135052
226784,-888972,1648668,3207824
212468,-831110,1531882,3281064
197620,-771428,1413344,3354768
182238,-709940,1293078,3428928
166321,-646653,1171096,3503540
149894,-581623,1047437,3578596
132938,-514829,922103,3654092
115459,-446306,795135,3730016
97474,-376089,666555,3806364
78983,-304178,536363,3883136
59983,-230594,404595,3960320
40483,-155351,271256,4037916
20489,-78484,136387,4115912
0,0,0,4194304
"""

#if RECORD_TRACE || os(macOS) || !PHONE_LAB
  import AVFoundation

  func recordTrace(_ e: Engine, _ tr: Trial, _ folder: URL) throws {
    let w = 960
    let h = 540
    #if os(iOS) && !PHONE_LAB
      let choice = tr.config.groups[0].load
    #else
      let choice = SequencePlan.featured
    #endif
    let frame = try Frame(e, choice.setting)
    let spec = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
    spec.storageMode = .shared
    spec.usage = .renderTarget
    guard let pic = e.device.makeTexture(descriptor: spec) else { throw LabError.resource }
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = pic
    pass.colorAttachments[0].storeAction = .store
    pass.colorAttachments[0].loadAction = .dontCare
    var log = "bits,section,index,elapsed,presented\n"
    for mode in [Version.compact, Version.four] {
      let stack = try frame.stack(mode)
      #if WARMED
        let selected = tr.config.groups.lastIndex(where: { $0.load == choice && $0.mode == mode })
      #else
        let selected = tr.config.groups.firstIndex(where: { $0.load == choice && $0.mode == mode })
      #endif
      guard let group = selected
      else { throw LabError.setup("missing trace") }
      let seq = tr.events.filter { $0.section == group && $0.presented > 0 && $0.elapsed < 2.5 }
      guard seq.count > 30 else { throw LabError.setup("short trace") }
      let path = folder.appendingPathComponent("poses\(mode.bits).mp4")
      let writer = try AVAssetWriter(outputURL: path, fileType: .mp4)
      let input = AVAssetWriterInput(
        mediaType: .video,
        outputSettings: [
          AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
          AVVideoCompressionPropertiesKey: [
            AVVideoAverageBitRateKey: 16_000_000, AVVideoAllowFrameReorderingKey: false,
            AVVideoMaxKeyFrameIntervalKey: 30,
          ],
        ])
      input.expectsMediaDataInRealTime = false
      let adapter = AVAssetWriterInputPixelBufferAdaptor(
        assetWriterInput: input,
        sourcePixelBufferAttributes: [
          kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
          kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
          kCVPixelBufferIOSurfacePropertiesKey as String: [:],
        ] as [String: Any])
      writer.add(input)
      guard writer.startWriting() else { throw writer.error ?? LabError.resource }
      writer.startSession(atSourceTime: .zero)
      guard let pool = adapter.pixelBufferPool else { throw LabError.resource }
      let deadline = CACurrentMediaTime() + 35
      for (j, r) in seq.enumerated() {
        try autoreleasepool {
          let c = try e.cmd()
          let p = Pose(r.elapsed)
          try frame.prepare(c, p)
          try frame.render(c, p, mode, stack)
          try e.displayFrame(c, pass, frame.out, nil, 0)
          try e.wait(c)
          while !input.isReadyForMoreMediaData {
            if writer.status != .writing || CACurrentMediaTime() > deadline {
              throw writer.error ?? LabError.resource
            }
            Thread.sleep(forTimeInterval: 0.002)
          }
          var px: CVPixelBuffer?
          guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &px) == kCVReturnSuccess, let px
          else { throw LabError.resource }
          CVPixelBufferLockBaseAddress(px, [])
          pic.getBytes(
            CVPixelBufferGetBaseAddress(px)!, bytesPerRow: CVPixelBufferGetBytesPerRow(px),
            from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
          CVPixelBufferUnlockBaseAddress(px, [])
          guard adapter.append(px, withPresentationTime: CMTime(value: Int64(j), timescale: 60))
          else { throw writer.error ?? LabError.resource }
          log += "\(mode.bits),\(group),\(j),\(r.elapsed),\(r.presented)\n"
        }
      }
      input.markAsFinished()
      let sem = DispatchSemaphore(value: 0)
      writer.finishWriting { sem.signal() }
      guard sem.wait(timeout: .now() + 12) == .success, writer.status == .completed else {
        throw writer.error ?? LabError.resource
      }
    }
    try log.write(to: folder.appendingPathComponent("poses.csv"), atomically: true, encoding: .utf8)
  }
#endif
