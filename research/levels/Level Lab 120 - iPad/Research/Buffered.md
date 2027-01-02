### A larger 4K workload with ordinary buffering

We enlarged the shared grid from 1040 × 585 to 1360 × 765 for both methods, keeping the hardware sampler and three slots. The smaller grid already filled the display on both paths. With the larger grid, four fields averaged **117.13 fps versus 103.80 fps** for six over roughly thirty seconds per method. There were **84 of 3,511** display intervals over 10.42 ms with four versus **484 of 3,113** with six. Each rate uses the total positive within-block intervals divided by their combined duration. The result fell short of a consistent 120 fps.

| Repetition | Six, fps | Four, fps | Long gaps, six / four |
|---|---:|---:|---:|
| [Forward](../Live/Pad/bigA/summary.csv) | 98.95 | 119.03 | 210 / 9 |
| [Reverse](../Live/Pad/bigB/summary.csv) | 110.32 | 118.33 | 96 / 16 |
| [Forward, with replay after timing](../Live/Pad/bigClip/summary.csv) | 102.13 | 114.04 | 178 / 59 |

<figure><video controls muted playsinline preload="metadata" poster="../Live/Buffered.png" src="../Live/Buffered.mp4"></video><figcaption>Three slots and a 4K render target. The first 2.5 seconds per mode of the third run are smoother than the full trial. The iPad re-rendered the poses after measurement for a 960 × 540 preview per side. <a href="../Live/Buffered.mp4">Open slow motion</a></figcaption></figure>

In Level Probe choose **4K demo**, reopen the grid menu and choose **4K output → 1360 × 765**. Keep **3 frames** selected. Run A/B measures a new session. The two methods use identical sources, grid, preview and timing policy. Long intervals reflect all causes of missed display updates. This is a selected stress test on one device.
