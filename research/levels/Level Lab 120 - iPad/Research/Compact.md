### What storage precision changes

A separate 5,120 timed commands and 120 RGB frame comparisons tested two storage formats with both methods. The 1080p results at grid 1040 isolate the effects. All median timings here include the full offscreen pipeline. The memory column includes the field and horizontal arrays at four levels. Six levels used 117.56 MiB in FP32 and 60.56 MiB in FP16. Texture alignment accounts for the small difference from the nominal ratio.

| Field storage / spatial read | Six, ms | Four, ms | Four, MiB | Saving from fewer fields |
|---|---:|---:|---:|---:|
| FP32 / explicit | 5.386 | 4.450 | 78.38 | 17.4% |
| FP16 / explicit | 3.675 | 3.315 | 40.38 | 9.8% |
| Centered FP16 / explicit | 3.682 | 3.318 | 40.38 | 9.9% |
| Centered FP16 / sampler | 3.467 | 2.790 | 40.38 | 19.5% |

Changing both field count and storage from six FP32 to four centered FP16 with manual spatial reads saved **38.4% of median GPU time and 65.7% of the two array allocations**. This comparison combines two interventions. The corresponding within-format time reduction is 9.9%. Against its own four-field FP32 reference, ordinary FP16 changed RGB codes by 0.01084 on average across the five tested settings and two poses. Centering reduced this to 0.00472, **56.4% less deviation**, with a 0.003 ms increase at grid 1040. The six-field values were 0.00942 and 0.00411. These averages weight each RGB channel sample equally, including repeated launches. All observed individual changes were at most one byte value.

The hardware sampler gave the lowest four-field times on this iPad and changed the ranking at small grids. At 4K with a 1040-wide grid, four centered fields took 7.657 ms versus 7.001 ms with six using explicit spatial reads. With the sampler those times became 5.112 and 6.135 ms, a 16.7% saving for four. The sampler path won all 64 four-versus-six pairs at each of the five settings. Its mean deviation from the corresponding FP32 reference was 0.00894 for four and 0.00799 for six. A convenient precision/performance tradeoff for these scenes does not certify the hardware interpolation error.

[Storage timings and byte changes](storage.csv) · [All matched savings](storage_pairs.csv) · [Saved output](storage.log)
