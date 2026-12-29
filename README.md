![hyperblur — Optical 4K Blur at 120Hz](https://raw.githubusercontent.com/Rahiche/hyperblur/main/doc/assets/hero_showcase.png)

# hyperblur

**Sub-millisecond 4K Gaussian blur and 120Hz Liquid Glass for Flutter.**

**[Try the Live Demo →](https://rahiche.github.io/hyperblur/)**

* **Fast:** Breaks the full-frame memory-copy barrier — up to **45× faster** than Apple MPS on iPhone 16 Pro, **150× faster** than separable Gaussian on Pixel 9 Pro, and **0.011 ms** on NVIDIA L4.
* **Smooth:** Blue-Noise Rotated Centrosymmetric (`BN-RC`) sampling and Sigg & Hadwiger 4-tap Cubic B-Spline reconstruction eliminate banding and blocky artifacts.
* **120Hz Ready:** Built with Impeller/Skia GPU shaders for silky-smooth frosted cards, modals, and live video backdrops.

---

## What Instant Blur Unlocks

### Liquid Glass Cards

![Liquid Glass UI Cards](https://raw.githubusercontent.com/Rahiche/hyperblur/main/doc/assets/demo_glass_ui.jpg)

### Optical Lens & Depth

![Optical Liquid Glass Lens](https://raw.githubusercontent.com/Rahiche/hyperblur/main/doc/assets/demo_optical_lens.jpg)

### Silky 4K Transitions

![Sharp to HyperBlur 4K Reveal](https://raw.githubusercontent.com/Rahiche/hyperblur/main/doc/assets/demo_curtain_reveal.jpg)

---

## Faster Than Copying Pixels.

![Cross-platform 4K GPU blur benchmark](https://raw.githubusercontent.com/Rahiche/hyperblur/main/doc/assets/speed_and_fidelity.png)

Hardware-verified across NVIDIA L4, Apple M3, iPhone 16 Pro, iPhone SE 3, Samsung Galaxy S24, and Google Pixel 9 Pro.

---

## Quick Start

```yaml
dependencies:
  hyperblur: ^0.2.0
```

### Multi-Card Zero-Copy Liquid Glass (`HyperBlurScope` — Recommended)

Share one tiny (`4–31 KB`) noise-free coarse blur field across any number of glass cards, navbars, or sheets with **zero per-card `BackdropFilter` copies** and **zero widget rebuilds**:

```dart
import 'package:hyperblur/hyperblur.dart';

HyperBlurScope(
  sigma: 32,
  tier: HyperBlurTier.balanced,
  updateEveryFrame: true, // or use HyperBlurScopeController for scroll-driven updates
  background: MyLiveFeedOrMap(),
  overlay: GridView.count(
    crossAxisCount: 2,
    children: [
      HyperBlurCard(child: const Text('Card 1')),
      HyperBlurCard(child: const Text('Card 2')),
    ],
  ),
);
```

### Standalone Drop-In Glass (`HyperBlurGlass` / `HyperBlur`)

When placed inside a `HyperBlurScope`, `HyperBlurGlass` and `HyperBlur` automatically upgrade to the shared zero-copy coarse lattice. Outside a scope, they render noise-free Liquid Glass automatically:

```dart
HyperBlurGlass(
  sigma: 28,
  tier: HyperBlurTier.balanced,
  child: const Text('Liquid Glass'),
);
```

---

## Learn More

* **[Usage & API Guide](https://github.com/Rahiche/hyperblur/blob/main/doc/USAGE.md)** — Quality tiers, shader pre-warming, zero-copy coarse backdrops, and mathematical helpers.
* **[Cross-Platform Benchmarks & Videos](https://github.com/Rahiche/hyperblur/blob/main/doc/BENCHMARKS.md)** — Full 6-GPU hardware results across CUDA, Metal, and OpenGL ES 3.2, plus 4K showcase videos.
* **[Results](https://github.com/Rahiche/hyperblur/blob/main/RESULTS.md)** — Signal theory, variance conservation, and multi-API GPU architecture.
