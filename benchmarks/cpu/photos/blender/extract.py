# SPDX-License-Identifier: GPL-2.0-or-later
"""Keep upstream CPU function bodies. Remove GPU paths and adapt surrounding types."""

import hashlib
import pathlib as p

s = p.Path("downsampled_gaussian_blur.cc").read_text()
assert (
    hashlib.sha256(s.encode()).hexdigest()
    == "d9754461ac20ab8df61253cc8100856f73b19c0d328096fae94396f6a88199d5"
)
s = s[: s.index("#include")] + s[s.index("static constexpr float max_working_sigma") :]


def chop(a, b):
    global s
    i = s.index(a)
    s = s[:i] + s[s.index(b, i) :]


chop("static void bind_as_bilinear_texture", "struct DownsampledImage")
chop("static void downsample_gpu", "static void downsample_cpu")
chop("static void gaussian_axis_gpu", "static void gaussian_axis_cpu")
chop("static void upsample_gpu", "static void upsample_cpu")
chop("  if (context.use_gpu()) {", "  else {\n    downsample_cpu")
s = s.replace("  else {\n    downsample_cpu", "  {\n    downsample_cpu")
chop("  if (context.use_gpu()) {", "  else {\n    gaussian_axis_cpu")
s = s.replace("  else {\n    gaussian_axis_cpu", "  {\n    gaussian_axis_cpu")
chop("  else if (context.use_gpu()) {", "  else {\n    upsample_cpu")
s = s[: s.index("void downsampled_gaussian_blur(")]
# Replace constructors/comparisons requiring Blender vector operators with equivalents.
for a, b in [
    ("source_offset == int2(0)", "eq(source_offset,int2(0))"),
    ("level != target_level", "!eq(level,target_level)"),
    ("candidate != next", "!eq(candidate,next)"),
    (
        "current.size ==\n                            size_at_level(candidate) * int2(1 << delta.x, 1 << delta.y)",
        "eq(current.size, size_at_level(candidate) * int2(1 << delta.x, 1 << delta.y))",
    ),
    ("level == int2(0)", "eq(level,int2(0))"),
    ("working.size == size", "eq(working.size,size)"),
    ("float4 color(0.0f);", "float4 color=float4(0.0f);"),
    ("float4 row(0.0f);", "float4 row=float4(0.0f);"),
    ("int2 level(0);", "int2 level=int2(0);"),
    (
        "const int4 max_index(size + 2 * padding - 1);",
        "const int4 max_index=int4(size + 2 * padding - 1);",
    ),
    ("const int2 samples_per_axis(", "const int2 samples_per_axis=int2("),
]:
    assert a in s, a
    s = s.replace(a, b)
p.Path("cpu.inc").write_text(s)
