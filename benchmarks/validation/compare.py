"""Generate an additional 4K sigma-64 control experiment in a fresh directory.

Run with python3 benchmarks/validation/compare.py <new-output-directory>.
Optionally append --stripes to test phase sensitivity without timing.
Build the generated files like verify_final.mm and shaders.metal. This uses the
repo's box chain as a control, not the original author's Smol Gaussian.
"""
from pathlib import Path
import sys
import subprocess

base = Path(__file__).resolve().parents[1] / "metal"
out = Path(sys.argv[1])
out.mkdir()
def original(name):
    return subprocess.check_output(["git", "show", f"BASELINEHASH:benchmarks/metal/{name}"],
                                   cwd=base, text=True)


host = original("verify_final.mm")
gpu = original("shaders.metal")


def change(text, old, new, count=1):
    assert text.count(old) == count, old
    return text.replace(old, new)


# Use the same RGBA8 input for the FP32 reference, score whole frames, and
# register both consumers at physical S=32 with the last partial tile included.
host = change(host, "{32.0f, 64.0f, 96.0f}", "{64.0f}")
host = change(host, "W >> i, H >> i", "(W+(1<<i)-1)>>i, (H+(1<<i)-1)>>i", 2)
host = change(host, "W >> kLevel, ch = H >> kLevel", "(W+S-1)/S, ch = (H+S-1)/S")
host = change(host, "psoRefH]; [enc setTexture:srcF32", "psoRefH]; [enc setTexture:srcTex")
host = change(host, "int margin = std::min(192, (int)std::ceil(sigma * 2.5f));", "int margin = 0;")
gpu = change(gpu, "/ float2(ow, oh);\n    float2 texSize",
             "/ (32.0f * float2(inTex.get_width(), inTex.get_height()));\n    float2 texSize")

# Time a native blit on the same pair of textures. Leave the original compute copy in.
host = change(host, '        double copyMs =', '''        auto blitMs = benchmarkGPU(queue, 30, 150, ^(id<MTLCommandBuffer> cb) {
            auto b = [cb blitCommandEncoder];
            [b copyFromTexture:srcTex toTexture:dstTex];
            [b endEncoding];
        });
        std::cout << "Control: 120x68 physical UV, full-image metrics, blit ms = " << blitMs << "\\n";
        double copyMs =''')
host = change(host, "FINAL VERIFIED", "REVIEW CONTROL")
# Give the baseline a prepass-only variant. Read its full result before MPS
# overwrites dstTex. Keep all methods' display passes outside the prepass timer.
a = host.index("            double smolMs =")
b = host.index("                [enc setComputePipelineState:psoCubicUp]", a)
pre = host[a:b].replace("double smolMs", "double preMs") + "                [enc endEncoding];\n            });\n"
host = host[:a] + pre + host[a:]
host = change(host, '            show("Smol Gaussian (Aras, Oct 2026)", smolMs, nil);', '')
host = change(host, '            { id<MTLCommandBuffer> cb = [queue commandBuffer]; [mpsBlur',
              '''            show("Repo box chain + residual Full", smolMs, dstTex);
            show("Repo box chain + residual Prepass", preMs, nil);
            { id<MTLCommandBuffer> cb = [queue commandBuffer]; [mpsBlur''')
host = change(host, '(same)', '--', 2)
host = change(host, "vsSmol", "vsBox")
host = change(host, 'show("Dual Kawase (SIGGRAPH 2015)", kawMs, nil);', 'show("Repo Kawase Full", kawMs, nil);')
host = change(host, '"[OURS] "', '""', 2)
host = change(host, '" ZeroCopy"', '" Prepass"')
if sys.argv[2:] == ["--stripes"]:
    # Change the test source and reporting only. The algorithm shaders and
    # full-output dispatches are identical to the equal-output control.
    gpu = change(gpu, "outTex.write(half4(half3(col), 1.0h), gid);",
                 "outTex.write(half4(half3((gid.x % 32u == p.frameIdx) ? 1.0h : 0.0h), 1.0h), gid);")
    host = change(host, "        // Generate scene", r"""
        std::cout << "phase,algorithm,mean_red,min_red,max_red\n";
        for (int phase=0; phase < 32; ++phase) @autoreleasepool {""")
    host = change(host, "1, 1.0f, 0, 0, 0, 0};\n            id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];\n            [enc setComputePipelineState:psoGen]",
                  "1, 1.0f, 0, 0, (uint32_t)phase, 0};\n            id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];\n            [enc setComputePipelineState:psoGen]")
    host = change(host, "    return 0;\n}", "    }\n    return 0;\n}")
    host = change(host, "    for (int i = 0; i < warmup; ++i)", "    warmup=0; iters=1;\n    for (int i = 0; i < warmup; ++i)")
    host = host[:host.index("        auto blitMs =")] + host[host.index("        for (float sigma :"):]
    host = host[:host.index('            std::cout << "\\n--- sigma')] + r"""
            auto stats = [&](const std::string& name, const std::vector<float>& rgb) {
                double total = 0, low = 255, high = 0;
                int count = 0;
                // Remove 4 sigma on all sides, an integer multiple of the period.
                for (int y=256; y < H-256; ++y) for (int x=256; x < W-256; ++x) {
                    double red = rgb[(y*W + x)*3]*255.0;
                    total += red;
                    low = std::min(low,red);
                    high = std::max(high,red);
                    ++count;
                }
                std::cout << phase << "," << name << "," << std::fixed << std::setprecision(5)
                          << total/count << "," << low << "," << high << "\n";
            };
            stats("FP32 reference", refImg);
            auto show = [&](const std::string& name, double, id<MTLTexture> tex) {
                if (!tex) return;
                copyPrivateToShared(queue, tex, sharedReadback);
                stats(name, readTextureRGBA8(sharedReadback));
            };
""" + host[host.index('            show("Repo box chain + residual Full"'):]

(out / "verify_final.mm").write_text(host)
(out / "shaders.metal").write_text(gpu)
