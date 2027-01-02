# Selective Focus

[View frame pacing and compare the 4K images](Results.html) · [Xcode project](Source/Examples/Glass/SelectiveFocus.xcodeproj)

## Main result

At 4K with three wide levels the second run reached **119.91 FPS with HyperBlurMetal and 109.11 with full-size MPS**. HyperBlur had a single 16.67 ms gap. Three of its four blocks reached 119.98. Full-size MPS ranged from 108.21 to 109.65 FPS. Both the Apple-only Gaussian pyramid and the HyperBlur grid prototype reached 119.98 FPS at three and six wide levels.

The direct HyperBlur version differed from full-size MPS by at most 2 out of 255 in the sampled RGB values of one phone frame. The shared-grid version differed by at most 1, the hybrid reduced MPS version by 3, and the Apple-only pyramid by 31. Different narrow filters, border handling and quantization can affect those differences. This is agreement with one reference implementation. It does not rank perceptual quality.

## What this answers

An editor can keep a band of the frame sharp and progressively soften the foreground and background. In this test the user can move and rotate the focus band while a transition plays. The source changes every frame, so caching the blurred versions of one still would miss the moving edge between the photos. This is a local prototype of a real editing operation. [Adobe describes tilt-shift editing](https://helpx.adobe.com/photoshop/desktop/effects-filters/blur-sharpen-filters/use-blur-gallery-depth-of-field-effects.html) and [Apple describes selective focus](https://developer.apple.com/documentation/coreimage/selectively-focusing-on-an-image).

Open the Mac app and drag vertically to move the band or horizontally to change its angle. Pause to inspect a pose. Use the bottom menus to switch methods, output resolution and the number of wide levels. Auto focus resumes the moving band. The built-in M3 display tops out at 60 Hz.

## Phone experiment

Two Firebase Test Lab runs requested 120 Hz on a physical iPhone 16 Pro running iOS 18.3. The jobs need not have used the same individual handset. Both use the release build without screen recording. Every frame composites two independently animated bundled photos with a diagonal wipe, computes a spatially varying blur into a full-size output, samples that in a final render pass and presents it. The 4K case processes a 3840 × 2160 texture and displays a 2032 × 1143 preview. The original Tokyo and Alps photos are each 1376 × 768. There is no live camera, 4K decoding, video writing or file export. An editor could choose to render a lower-resolution preview.

* The [first run](Results/survey-summary.csv) swept seven resolution and level combinations for the two full-size approaches. Each had two 1.6 s measured blocks preceded by 0.55 s warm-ups. At 4K with three wide levels, HyperBlurMetal presented 119.98 FPS and full-size MPS presented 109.93. At four levels they fell to 102.57 and 93.60. The first 1440p six-level HyperBlur block ran at 103.56 FPS and the next at 119.98, with both MPS blocks at 119.98. All are retained.
* The [second run](Results/confirm-summary.csv) revisited the three-level 4K setting chosen from that sweep. It used 0.8 s warm-ups and 3.5 s samples with reversed method order at the end. Each full-size method had four measured blocks, 14 s each in total. An additional 4K comparison tested the optimized implementations at six wide levels. [Block breakdown](Results/confirm-frames.blocks.csv) · [First run frames](Results/survey-frames.csv) · [Second run frames](Results/confirm-frames.csv)
* The rate is the count of positive presentation intervals divided by the sum of elapsed presentation time across blocks of the same configuration. No gap crosses a block boundary. Each frame has a [Metal presentedTime](https://developer.apple.com/documentation/metal/mtldrawable/presentedtime), and GPU command-buffer time is logged separately. Up to three frames can be in flight. The shortfall column estimates the difference between measured intervals and the number of 120 Hz periods in each block. A longer interval does not imply a submitted frame was discarded. No test here establishes thermal endurance or energy use.

## Which code ran

[Track.swift](Source/Examples/Glass/App/Track.swift) encodes the filters. [Glass.metal](Source/Examples/Glass/App/Glass.metal) generates the source image, focus mask and composite. The mask defines the requested blur per pixel, with a sharp band and smooth falloff up to 60 source pixels. All stacks interpolate adjacent levels by variance. Three wide levels are 12, 26.83 and 60. The compositor also uses the original and two narrow approximations at 2.3 and 5. This approximates variable Gaussian blur. It does not perform foreground occlusion, depth inference or physical lens simulation.

| Method | How the wide blur is computed |
|---|---|
| HyperBlur | Original 0.1.0 Plan.encode for every wide level. Each writes a full-size BGRA8 texture. The variable compositor and access to narrow inputs are local additions. |
| MPS | MPSImageGaussianBlur with the same nominal sigma, clamped edges and full-size output per level. Both full-size methods use identical narrow inputs. |
| HyperBlur grids | Experimental extension. A shared prefilter feeds the original smoothing and refinement kernels, and the compositor samples the compact grids directly. |
| Reduced MPS | The same HyperBlur prefilter, then MPS at one eighth width and height with variance correction. |
| MPS pyramid | Apple-only filtering with MPSImageGaussianPyramid and one-eighth-scale MPS Gaussian blurs. The compositor adjusts for the pyramid sample positions. |
| Core Image | CIMaskedVariableBlur with the same grayscale mask and a nominal radius of 60. It does not use discrete levels. Its measured blur profile differs, so its performance is contextual. |

The code preallocates resources for switching between methods. The grid paths skip full-size intermediate writes, though the comparison app reserves memory for the full-size alternatives. Use the grid design in isolation to eliminate those allocations. Neither the variable compositor nor the shared-grid hooks are in the released library.

## Visual checks

The [phone measurements](Results/confirm-quality.csv) pair each edge profile with a sampled RGB comparison against full-size MPS. Edge rows list the width, count, method and 11 transition widths from the center toward the top at 5% height intervals. The RGB rows give method, channel count, mean absolute difference and maximum absolute difference in 8-bit codes, sampling every seventeenth pixel. These checks run after timing. The [M3 step profiles](Results/edges.csv) and [M3 full-frame comparisons](Results/pixels.csv) use the same fixed pose. The images in the viewer come from the M3. A step and a single picture cannot establish quality across motion or arbitrary content.

## Reproduce

Run locally with Xcode, Swift and Python 3 installed. Building and running locally does not launch cloud jobs.

```sh
./compile.sh mac
./verify.sh
python3 quality.py > Results/pixels.csv
./rebuild.sh
node validate.js
```

The quality script needs Pillow and NumPy. The analysis and HTML generator use the standard library. For a separate Mac test, run `./offline.sh`. [Offline throughput](Results/offline.csv) times two 240-frame blocks per method with 16 warm-ups each, including CPU submission and GPU completion. It does not measure presentation. The original Mac display smoke test under Results/extras used an earlier 1440p schedule and a 60 Hz display.

The source is a standalone copy based on the earlier Glass Harbor example, with the demo assets included. Results/original and Results/second preserve the Swift app files as tested for the two phone builds. Copy those files into Source/Examples/Glass/App in a fresh copy if reproducing a particular revision. The current Mac app defaults to 4K and three wide strengths. The later cleanup includes a fix for the Mac-only offline benchmark, which is excluded from both iOS builds.

On a physical device, open the Xcode project and select the iOS scheme with your own signing team. For unattended cloud tests, package.sh signs an IPA with the local Apple Development identity. The survey and confirm build modes use the supplied GameLoop.plist. The separate phone.sh script uploads a build to the configured Firebase project and can incur device charges. fetch.sh retrieves the CSVs through the corresponding gcloud log. Each script takes survey or confirm as its argument. The [Firebase game loop guide](https://firebase.google.com/docs/test-lab/ios/run-game-loop-test) describes the workflow.
