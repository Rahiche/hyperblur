# SPDX-License-Identifier: GPL-2.0-or-later
# Run with Blender 5.4.0 alpha in background mode. No benchmark timing here.
import ctypes as c
import json
import os
from pathlib import Path

import bpy
import numpy as np

lib = c.CDLL("./blender.so")
lib.blender.argtypes = [c.c_void_p, c.c_void_p, c.c_int, c.c_int, c.c_float]
lib.blender.restype = None
s = bpy.context.scene
s.render.engine = "CYCLES"
s.cycles.samples = 1
s.cycles.use_denoising = False
s.cycles.device = "CPU"
s.render.threads_mode = "FIXED"
s.render.threads = 1
s.render.resolution_percentage = 100
s.render.image_settings.file_format = "OPEN_EXR"
s.render.image_settings.color_depth = "32"
s.render.image_settings.color_mode = "RGBA"
s.render.use_compositing = True
if hasattr(s.render, "compositor_device"):
    s.render.compositor_device = "CPU"
if hasattr(s.render, "compositor_precision"):
    s.render.compositor_precision = "FULL"
tree = bpy.data.node_groups.new("Test", "CompositorNodeTree")
s.compositing_node_group = tree
tree.interface.new_socket(name="Image", in_out="OUTPUT", socket_type="NodeSocketColor")
out = tree.nodes.new("NodeGroupOutput")
im = tree.nodes.new("CompositorNodeImage")
blur = tree.nodes.new("CompositorNodeBlur")
print("Sockets", [(v.name, str(getattr(v, "default_value", ""))) for v in blur.inputs], flush=True)
blur.inputs["Extend Bounds"].default_value = False
assert blur.inputs["Type"].default_value in ("Fast Gaussian", "FAST_GAUSS")
tree.links.new(im.outputs[0], blur.inputs[0])
tree.links.new(blur.outputs[0], out.inputs[0])
rows = []
for w, h in [(384, 288), (1344, 864)]:
    s.render.resolution_x = w
    s.render.resolution_y = h
    image = bpy.data.images.new("benchmark", w, h, alpha=True, float_buffer=True)
    image.colorspace_settings.name = "Non-Color"
    src = np.random.default_rng(912).random((h, w, 4), dtype=np.float32)
    src[: h // 2, : w // 2, :3] = 0.1
    src[:, w // 2 : w // 2 + 6, :3] = 1.0
    src[:4, :, :3] = [1.0, 0.0, 0.4]
    src[:, :3, :3] = [0.0, 1.0, 0.0]
    src[:, :, 3] = 1.0
    image.pixels.foreach_set(src.ravel())
    image.update()
    im.image = image
    for sig in [16, 32, 48, 64, 96]:
        expect = np.empty_like(src)
        lib.blender(src.ctypes.data, expect.ctypes.data, w, h, sig)
        blur.inputs["Size"].default_value = (3 * sig,) * len(blur.inputs["Size"].default_value)
        s.render.filepath = os.path.abspath("validation.exr")
        bpy.ops.render.render(write_still=True)
        actual = bpy.data.images.load(s.render.filepath, check_existing=False)
        a = np.empty_like(src)
        actual.pixels.foreach_get(a.reshape(-1))
        bpy.data.images.remove(actual)
        diff = np.abs(a - expect)
        rows.append(
            {
                "w": w,
                "h": h,
                "sigma": sig,
                "max": float(diff.max()),
                "mean": float(diff.mean()),
                "rms": float((diff**2).mean() ** 0.5),
            }
        )
        print("VALIDATION", rows[-1], flush=True)
Path("validated.json").write_text(json.dumps(rows, indent=1))
assert max(r["max"] for r in rows) < 2e-5
