# Qwen4‑35B‑A3B encodings: quantization, Engram tables, and speculative decoding

**Snapshot: 2026‑12‑11.** All sizes are decimal GB unless marked GiB. “Resident” means weights in RAM/VRAM with the Engram on SSD, before KV cache and runtime buffers. “Download” includes the Engram shard.

---

## 1. The model is three different things

Qwen4‑35B‑A3B is not a uniform 35B dense transformer. It has:

| Component | Size | Role | Best placement |
|---|---:|---|---|
| **Transformer backbone** | ~35B total, ~3B active | 40 layers, 256 experts, 8 active per token | GPU / unified memory |
| **Engram** | **20.48B** params (160,003,584 × 128) | n-gram embedding lookup, read per token | SSD via mmap; optionally RAM |
| **MTP head** | 0.49–1.72 GB (quant-dependent) | multi-token prediction for speculative decode | GPU, small |
| **Vision encoder** | ~0.45B (0.9 GB BF16 projector) | image input | GPU, optional |

This is why “4-bit” is ambiguous. A 4-bit transformer + 8-bit Engram is a different object from a 4-bit transformer + 4-bit Engram, even at similar average bit width. The best encodings quantize the **backbone**, the **Engram**, and the **MTP/vision heads** independently.

### Why the Engram can live on SSD

The Engram is a lookup table. Each token selects a row; the row is read, not multiplied across the whole table. On current upstream llama.cpp, `--defer-ple` keeps the sparse table on disk and `-ot per_layer_token_embd=CPU` keeps the PLE tensor off the GPU. Unsloth’s older `--load-mode mmap --lazy-mode on` does the same on builds that expose it. That is the difference between a 36 GB download and a 24.7 GB resident working set.

The trade-off is storage latency and random-read throughput, not FLOPs. A fast NVMe SSD is strongly recommended. On a 32 GB laptop, the Engram on SSD is what makes a 24.7 GB Q4 model viable.

---

## 2. Quantization families

| Family | What is quantized | Granularity | Strong point | Weak point |
|---|---|---|---|---|
| **GGUF K-quants / I-quants** | Backbone tensors | Per-tensor / per-block, dynamic mixes | Broad engine support; predictable memory | Naive mixes waste bits on insensitive tensors |
| **Unsloth Dynamic (UD)** | Backbone + separate Engram | Per-tensor dynamic; layer-specific bit allocation | Best documented quality/size curve; MTP + vision | GGUF-only; some small quants loop |
| **GSQ‑RCO** | Backbone | Per-tensor mixed-precision search | Near-BF16 benchmark recovery at 3.25 bpw | Needs recent llama.cpp; separate Engram |
| **Strata QAT** | Experts + PLE | QAT, sensitivity-aware expert allocation | Excellent low-memory quality | Proprietary `.strata` engine |
| **MLX affine / oQ** | Backbone + N-gram | Per-layer/per-tensor mixed precision | Apple-native speed; SSD N-gram offload | Apple-only |
| **Trellis / Lloyd–Max** | Backbone + N-gram | Codebook/trellis | Very low bit width | Custom runtime; lower accuracy |
| **NVFP4** | Experts | Block-scaled FP4 | Blackwell tensor-core throughput | NVIDIA-only; not unified-memory laptops |
| **EXL3** | Backbone | ExLlamaV3 | Fast on NVIDIA | Not relevant for Mac/AMD iGPU |

---

## 3. Unsloth Dynamic v3.1: the reference GGUF family

Unsloth publishes 21 dynamic GGUFs with a separate Engram and embedded MTP. The full table (measured by Unsloth; `pp4096`/`tg128` on an NVIDIA B200, so use them for relative engine throughput, not laptop predictions):

| Quant | Engram | MoE total | Download | Resident (Engram on disk) | Mean KLD | Top‑1 | Accuracy vs BF16 | pp4096 t/s | tg128 t/s |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| UD‑IQ1_S | IQ4_NL / 11.5 | 7.6 | 21.3 | 9.8 | 0.3008 | 80.10% | 89.6% (−5.8) | 6887 | 168.2 |
| UD‑IQ1_M | IQ4_NL / 11.5 | 8.6 | 22.3 | 10.8 | 0.2458 | 81.99% | 93.4% (−1.9) | 6697 | 165.9 |
| UD‑IQ2_XXS | IQ4_NL / 11.5 | 9.5 | 23.4 | 11.9 | 0.1935 | 84.00% | 93.6% (−1.8) | 6942 | 165.0 |
| UD‑IQ2_XS | IQ4_NL / 11.5 | 10.4 | 24.5 | 13.0 | 0.1616 | 85.42% | 93.8% (−1.6) | 6647 | 162.4 |
| UD‑IQ2_S | IQ4_NL / 11.5 | 11.6 | 25.5 | 14.0 | 0.1312 | 86.80% | 94.7% (−0.7) | 6431 | 157.3 |
| UD‑IQ2_M | IQ4_NL / 11.5 | 12.6 | 26.6 | 15.1 | 0.1084 | 88.00% | 94.3% (−1.0) | 6511 | 156.9 |
| UD‑Q2_K_XL | IQ4_NL / 11.5 | 13.4 | 27.7 | 16.2 | 0.0928 | 88.98% | 94.8% (−0.6) | 6588 | 159.0 |
| UD‑IQ3_XXS | IQ4_NL / 11.5 | 14.4 | 28.7 | 17.2 | 0.0760 | 89.96% | 94.8% (−0.5) | 6881 | 163.1 |
| UD‑IQ3_S | IQ4_NL / 11.5 | 15.7 | 29.8 | 18.3 | 0.0664 | 90.66% | 94.7% (−0.7) | 6561 | 168.0 |
| UD‑Q3_K_XL | IQ4_NL / 11.5 | 16.4 | 30.9 | 19.4 | 0.0569 | 91.39% | 94.0% (−1.3) | 6606 | 170.6 |
| **UD‑IQ4_XS** | IQ4_NL / 11.5 | 17.7 | 32.0 | **20.5** | **0.0532** | **91.83%** | **95.2% (−0.1)** | 6148 | 172.3 |
| UD‑IQ4_NL | IQ4_NL / 11.5 | 18.5 | 33.1 | 21.6 | 0.0474 | 92.34% | 95.0% (−0.3) | 7075 | 171.8 |
| UD‑Q4_K_S | IQ4_NL / 11.5 | 19.5 | 34.2 | 22.7 | 0.0429 | 92.72% | 94.5% (−0.8) | 6159 | 171.4 |
| UD‑Q4_K_M | IQ4_NL / 11.5 | 20.4 | 35.2 | 23.7 | 0.0387 | 93.20% | 94.4% (−0.9) | 7450 | 169.7 |
| **UD‑Q4_K_XL** | IQ4_NL / 11.5 | 21.6 | 36.2 | **24.7** | **0.0375** | **93.20%** | **95.0% (−0.3)** | 7533 | 167.3 |
| UD‑Q5_K_S | Q5_1 / 15.4 | 22.3 | 41.3 | 25.9 | 0.0319 | 93.78% | 95.3% (0.0) | 6503 | 168.7 |
| UD‑Q5_K_M | Q5_1 / 15.4 | 23.8 | 42.4 | 27.0 | 0.0292 | 94.00% | 95.2% (−0.2) | 6849 | 169.1 |
| UD‑Q5_K_XL | Q5_1 / 15.4 | 24.4 | 43.2 | 27.8 | 0.0278 | 94.20% | 95.0% (−0.3) | 6698 | 168.7 |
| UD‑Q6_K | Q8_0 / 21.8 | 25.5 | 50.9 | 29.2 | 0.0259 | 94.35% | 95.3% (0.0) | 6816 | 167.0 |
| **UD‑Q6_K_XL** | Q8_0 / 21.8 | 26.6 | 52.2 | **30.5** | **0.0247** | **94.52%** | **94.9% (−0.4)** | 7119 | 167.9 |
| **UD‑Q8_K_XL** | Q8_0 / 21.8 | 34.6 | 62.3 | **40.5** | **0.0171** | **95.49%** | **94.8% (−0.5)** | 7727 | 152.5 |

Key observations:

- **The KLD curve flattens above Q4.** Q4_K_XL → Q6_K_XL cuts KLD by 34%; Q6 → Q8 cuts only 31% for +10 GB. The quality gain per GB is best up to Q4/Q5.
- **Q4_K_XL is the 4-bit sweet spot.** IQ4_XS is smaller but has worse KLD; Q4_K_XL is the best 4-bit quality at 24.7 GB resident.
- **Q8_K_XL is the best GGUF quality**, but 40.5 GB resident and 62.3 GB download. It fits 64 GB Macs; on 32 GB it does not.
- **Small quants loop.** IQ1_S/IQ1_M/IQ2_XXS need `min_p=0.01`, `presence_penalty=1.5`; Unsloth recommends avoiding them for agentic work.
- **Accuracy is noisy.** UD-Q6_K_XL scores 94.9% while UD-Q6_K scores 95.3%; do not overfit a 0.4-point difference.

---

## 4. The Engram table: quantize it separately

Unsloth’s measurements with UD‑Q4_K_XL:

| Engram | Size | RMSE vs BF16 | Mean KLD with Q4_K_XL | Verdict |
|---|---:|---:|---:|---|
| **BF16** | 40.96 GB | 0 | 0.0352 | Lossless; no measurable gain over Q8_0. |
| **Q8_0** | **21.76 GB** | **0.0053** | **0.0352** | **Sweet spot.** Same KLD as BF16; ~6% better than IQ4_NL. |
| **Q5_1** | 15.36 GB | 0.0377 | 0.0358 | Middle ground; bundled with UD‑Q5. |
| **IQ4_NL** | 11.52 GB | 0.0758 | 0.0375 | Bundled with UD‑IQ1…Q4; good for 32 GB. |

Unsloth’s own summary:

- A **Q8_0** table reduced mean KLD by about **6%** on UD‑Q4_K_XL versus IQ4_NL.
- **BF16** showed **no improvement** versus Q8_0.
- Dropping UD‑Q8_K_XL to IQ4_NL raised mean KLD by **33%**.

**Recommendation:**

- 32 GB: **IQ4_NL or Q5_1** if you are memory/disk constrained. If you have 4–6 GB of headroom, use Q8_0.
- 64 GB: **Q8_0**. It is the quality/disk sweet spot; BF16 is not worth 19 GB extra.
- Do **not** use a sub-4-bit Engram for coding/agentic work unless you are deliberately trading quality for memory (LookAtMyQuant’s 2.66-bit table is the extreme example).

### 4.1 Lower-bit layers + a higher-accuracy Engram: does it pay?

The tempting combination is “spend less on the backbone, spend more on the Engram.” The sizes below replace the bundled IQ4_NL/Q5_1 table with Q8_0 or BF16; **resident RAM does not change**, because the Engram stays on SSD. Download changes by the difference in table size.

| Backbone + Engram | Download | Resident | Mean KLD | Evidence | Verdict |
|---|---:|---:|---|---|---|
| UD‑IQ2_M + Q8_0 | 36.8 GB | 15.1 GB | 0.102–0.106 | est. | Reject: backbone too noisy; IQ1/IQ2 loop. |
| UD‑Q2_K_XL + Q8_0 | 37.9 GB | 16.2 GB | 0.087–0.091 | est. | Reject. |
| UD‑IQ3_XXS + Q8_0 | 38.9 GB | 17.2 GB | 0.071–0.074 | est. | Dominated by Q3_K_XL + IQ4_NL. |
| UD‑Q3_K_XL + Q8_0 | 41.1 GB | 19.4 GB | 0.053–0.055 | est. | No advantage over IQ4_XS + IQ4_NL; +9 GB download. |
| UD‑IQ4_XS + Q8_0 | 42.2 GB | 20.5 GB | 0.050–0.051 | est. | Only if 20.5 GB resident is the hard limit. |
| **UD‑Q4_K_XL + Q8_0** | **46.4 GB** | **24.7 GB** | **0.0352** | measured | **Best low-layer + high-Engram combo if 24.7 GB fits.** |
| UD‑Q5_K_XL + Q8_0 | 49.6 GB | 27.8 GB | ≈0.026–0.027 | est. | Dominated by Q6_K_XL + Q8_0. |
| **UD‑Q6_K_XL + Q8_0** | **52.2 GB** | **30.5 GB** | **0.0247** | measured | **64 GB default.** |
| UD‑Q8_K_XL + Q8_0 | 62.3 GB | 40.5 GB | 0.0171 | measured | Maximum GGUF quality; 64 GB with headroom. |
| UD‑Q4_K_XL + BF16 | 65.6 GB | 24.7 GB | 0.0352 | measured | Reject: +19.2 GB download for no gain over Q8_0. |
| **GSQ‑RCO IQ3_XXS + Q8_0** | **37.3 GB** | **15.5 GB** | 100.2% benchmark recovery | publisher | **32 GB AMD default.** The 3.25 bpw backbone is the exception: it is validated with Q8, not IQ4. |

KLD estimates use the measured UD‑Q4_K_XL Engram delta as a bracket: 6% relative (0.0375 → 0.0352) and 0.0023 absolute. They are **not** measured for the lower-bit backbones, and the true Engram gain is likely smaller there because backbone error dominates. The ordering and the “reject/dominated” calls do not depend on the exact estimate.

What the combination table says:

- **Q8_0 is the highest useful Engram.** BF16 ties Q8_0 on KLD and costs 19.2 GB more. There is no reason to choose BF16 on a laptop.
- **The crossover is Q4.** At Q4, upgrading IQ4_NL → Q8_0 cuts KLD from 0.0375 to 0.0352 for +10.24 GB of disk and zero resident RAM. Below Q4, the same +10.24 GB is better spent moving the backbone up a tier:
  - Q3_K_XL + Q8_0 (41.1 GB download, 19.4 GB resident, ~0.053–0.055) is not better than IQ4_XS + IQ4_NL (32.0 GB, 20.5 GB, 0.0532), and costs 9 GB more download.
  - IQ4_XS + Q8_0 (42.2 GB, 20.5 GB, ~0.050–0.051) is not better than Q4_K_XL + IQ4_NL (36.2 GB, 24.7 GB, 0.0375). The Q4+IQ4 build is 6 GB smaller and materially better if its 24.7 GB resident set fits.
  - Q5_K_XL + Q8_0 is squeezed: Q6_K_XL + Q8_0 is only +2.7 GB resident and +2.6 GB download, with lower KLD.
- **Q4_K_XL + Q8_0 is the sweet spot** when 24.7 GB resident is acceptable: KLD 0.0352, download 46.4 GB, and no extra RAM over Q4+IQ4. On 32 GB it is tight; on 64 GB it is a headroom option.
- **Q6_K_XL + Q8_0 remains the 64 GB default.** It is 5.8 GB larger resident and download than Q4+Q8, and cuts KLD by 30%.
- **GSQ‑RCO is the exception below 4 bits.** Its per-tensor search is validated with a Q8 Engram and recovers 100.2% of BF16 on the publisher’s benchmark average; that is why it is the 32 GB Framework AMD default. Do not “upgrade” it to BF16.

### Why not put the Engram in VRAM?

On a 16 GB iGPU or a 24 GB GPU, a 21.76 GB Q8 Engram cannot fit with the backbone. Keeping it on SSD is what allows a 14–24 GB backbone to stay resident. On a 64 GB Mac, you *can* keep Q8 in RAM, but you lose 21.76 GB that could hold a larger backbone or more context. The measured decode penalty for SSD Engram is small because only a few rows are read per token.

---

## 5. GSQ‑RCO: the best 3.25 bpw build

GSQ‑RCO (ISTA‑DASLab) uses per-tensor mixed-precision search to target **3.25 average bits per weight**. The published IQ3_XXS build:

- **Backbone:** 14.03 GB.
- **Embedding:** 1.02 GB.
- **Engram:** Q8_0 21.76 GB or BF16 40.96 GB, separate; SSD-mappable.
- **Download:** 15.54 GB model + 21.76 GB Q8 Engram = **37.3 GB**.
- **Resident:** ~15.5 GB with the Engram on SSD.

Quality (publisher, five benchmarks):

| Benchmark | Recovery vs BF16 |
|---|---:|
| LiveCodeBench v6 | 100.5% |
| SciCode | 98.1% |
| IFBench | 101.4% |
| AA‑LCR | 103.8% |
| CritPt | 97.6% |
| **Average** | **100.2%** |
| Coding average | 99.1% |
| Agentic average | 102.5% |

This is benchmark parity, not a claim that IQ3_XXS has lower KLD than Q4_K_XL. At 3.25 bpw it is remarkable, and it fits a 16 GB iGPU UMA buffer. That makes it the best 32 GB Framework 13 AMD option.

**Caveats:** requires a recent llama.cpp with GSQ/RCO support; older builds fail to load. The Engram is a separate file. Benchmark parity on five suites does not guarantee better code completion on your repository.

---

## 6. Strata: QAT packs with a separate PLE

Strata’s Qwen4 packs use quantization-aware training and a separate PLE (Engram) shard:

| Pack | Size | Engram | Total if both in memory | Top‑1 | Mean KLD |
|---|---:|---:|---:|---:|---:|
| **Compact** | 11.49 GB | 11.52 GB (Q4) | 23.01 GB | 89.3% | 0.1278 |
| **Balanced** | 22.64 GB | 21.76 GB (Q8) | 44.40 GB | 96.8% | 0.0366 |
| **Ultra** | 28.08 GB | 21.76 GB (Q8) | 49.84 GB | 97.6% | 0.0262 |

Strata’s comparison puts Balanced/Ultra ahead of Unsloth UD‑Q4_K_XL on top‑1 and KLD. The catch is the **engine**: `.strata` files are not loadable by llama.cpp or MLX. The Strata app/engine supports Apple Silicon Metal, NVIDIA, AMD RX 7000/9000 dGPUs, and Strix Halo, but **not the Radeon 780M iGPU** in the Framework 13. On a Mac, Balanced/Ultra are credible alternatives to GGUF; on the Framework, use GGUF.

Strata also uses a DFlash 2 drafter (0.55 GB) and can stream cold experts from SSD on smaller-memory machines.

---

## 7. oQ (oMLX): the Apple quality leader

oQ is a sensitivity-driven mixed-precision MLX format with a **separate N-gram policy** and SSD N-gram offload:

| Variant | Effective bpw | Total | With SSD N-gram offload | Engram |
|---|---:|---:|---:|---:|
| **oQ4e** | 4.958 | 35.2 GB | **22.4 GB** | 12.8 GB |
| **oQ6e** | 6.859 | 48.7 GB | **30.8 GB** | 17.9 GB |
| **oQ8e** | 8.736 | 62.1 GB | **39.0 GB** | 23.0 GB |

oQ4e’s published comparison:

| Build | Mean KLD | Top‑1 |
|---|---:|---:|
| **oQ4e** | **0.0337** | **93.54%** |
| Unsloth UD‑Q4_K_XL | 0.0375 | 93.20% |

So oQ4e is slightly better than the best 4-bit GGUF at a similar effective bit rate, and its SSD offload makes a 32 GB Mac viable. oQ6e/oQ8e are positioned above it; exact KLD/top‑1 values were not published in their cards at snapshot.

**Caveats:** Apple-only, requires oMLX for SSD offload and MTP, and not usable from llama.cpp. The N-gram table stays in memory by default; enabling SSD N-gram Offload is what gets you to 22.4/30.8/39.0 GB.

---

## 8. LookAtMyQuant: 14.7 GB at 2.66 bpw

LookAtMyQuant uses trellis-coded quantization with Lloyd–Max codebooks and a **2.66-bit N-gram table streamed from SSD**.

- **RAM:** 14.7 GB.
- **Disk:** 21.69 GB including 7.07 GB N-gram.
- **Accuracy:** 88.59% on the publisher’s suite.
- **Speed:** 64.7 tok/s on an M5 Max; 78.4 tok/s with the drafter.

This is the best memory efficiency in the comparison, but it is a **custom runtime** (`lamq`), not GGUF/MLX. It does not expose a standard OpenAI-compatible server in the model card, so integrating it with Pi/OpenCode requires an adapter. Use it when 32 GB is a hard ceiling and you can tolerate lower accuracy.

---

## 9. Basalt NVFP4: Blackwell-only

Basalt’s NVFP4 build is **34.4 GB**: NVFP4 routed experts, int8 dense layers, IQ4_NL Engram streamed from SSD. Published quality: **93.67% top‑1**, **KLD 0.0351** on a 417-conversation suite. It is competitive with 4-bit GGUF/MLX, but it requires NVIDIA Blackwell tensor cores. It is not an option for a Framework 13 AMD or an Apple Silicon Mac; on an RTX 50-series laptop with 16 GB VRAM, it still needs offload.

---

## 10. Speculative decoding is not quantization

MTP and DFlash 2 are **decode accelerators**, not encodings. They change tokens/second, not bits/weight.

| Method | What it is | Speedup | Notes |
|---|---|---|---|
| **MTP** | 0.49–1.72 GB multi-token prediction head in the model | 1.2–1.4× | `--spec-type mtp:n_max=2` on current upstream; older builds use `--spec-type draft-mtp --spec-draft-n-max 2`. Embedded in Unsloth, GSQ‑RCO, oQ, Strata. |
| **DFlash 2** | Separate 0.55 GB drafter | 1.3–1.7× | Used by Strata and some MLX builds; extra memory. |
| **N-gram prompt lookup** | Classic prompt-lookup drafter | workload-dependent | Not the Qwen4 Engram. Helps repetitive code/editing, not novel prose. |

Unsloth’s measured MTP effect on M5 Max 128 GB (UD‑Q4_K_XL): **91.2 → 118.8 tok/s** (+30%). On RTX 5090: **174.9 → 224.0 tok/s** (+28%). On RTX Spark: **62.8 → 84.9 tok/s** (+35%).

MTP weights matter: Qwen’s updated MTP head is in current builds; older MTP heads underperform. If your build has an old head, disable MTP rather than accept a bad draft acceptance rate.

---

## 11. What to choose

### 32 GB

| Platform | Choice | Resident | Download | Why |
|---|---|---:|---:|---|
| **Framework 13 AMD 7040** | **GSQ‑RCO IQ3_XXS** + Q8 Engram SSD | 15.5 GB | 37.3 GB | Fits 16 GB UMA; 100.2% benchmark recovery. |
| **Framework 13 AMD, quality-first** | **Unsloth UD‑IQ4_XS** + IQ4_NL Engram | 20.5 GB | 32.0 GB | Better KLD; may split to CPU if the iGPU can’t hold 20.5 GB. |
| **Mac, safe** | **Unsloth UD‑IQ4_XS** | 20.5 GB | 32.0 GB | Leaves ~11 GB for macOS/context. |
| **Mac, max 4-bit** | **Unsloth UD‑Q4_K_XL** | 24.7 GB | 36.2 GB | Best 4-bit GGUF; raise `iogpu.wired_limit_mb` or close apps. |
| **Mac, MLX** | **oQ4e** with SSD N-gram offload | 22.4 GB | 35.2 GB | Slightly better than UD‑Q4_K_XL; Apple-only. |

### 64 GB

| Platform | Choice | Resident | Download | Why |
|---|---|---:|---:|---|
| **Any GGUF** | **Unsloth UD‑Q6_K_XL** | 30.5 GB | 52.2 GB | Best balance; Q8 Engram bundled. |
| **Any GGUF, max** | **Unsloth UD‑Q8_K_XL** | 40.5 GB | 62.3 GB | Lowest KLD; fits 64 GB with Engram on SSD. |
| **Mac MLX** | **oQ6e** / **oQ8e** | 30.8 / 39.0 GB | 48.7 / 62.1 GB | Best Apple-only quality per byte. |
| **Framework AMD** | **UD‑Q6_K_XL** | 30.5 GB | 52.2 GB | Use Vulkan/GTT; fall back to GSQ‑RCO IQ3_XXS if the driver refuses. |

### Never

- **Naive MLX 4-bit** (`mlx_lm.convert -q`): mean KLD 0.3356, top‑1 79.44%, PPL +21% vs BF16. Unsloth’s dynamic MLX 4-bit is 87% better; use that instead.
- **Sub-4-bit Engram + sub-4-bit backbone** on 32 GB for agentic work: quality falls faster than memory.
- **BF16 Engram** over Q8_0: 19 GB extra for no measurable KLD gain.

---

## 12. Sources and measurement caveats

- Unsloth Qwen4 guide and full quant table: <https://unsloth.ai/docs/models/qwen4>
- Unsloth GGUF: <https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF>
- GSQ‑RCO: <https://huggingface.co/ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF>
- Strata: <https://huggingface.co/strata-engine/Qwen4-35B-A3B-Strata> and <https://github.com/Niko1221/Strata>
- oQ4e: <https://huggingface.co/mlx-community/Qwen4-35B-A3B-oQ4e-mtp>
- oQ6e: <https://huggingface.co/mlx-community/Qwen4-35B-A3B-oQ6e-mtp>
- oQ8e: <https://huggingface.co/mlx-community/Qwen4-35B-A3B-oQ8e-mtp>
- Unsloth MLX 4-bit: <https://huggingface.co/unsloth/Qwen4-35B-A3B-MLX-4bit>
- LookAtMyQuant: <https://huggingface.co/shinmegamiboson/Qwen4-35B-A3B-LookAtMyQuant-14.7GB>
- Basalt: <https://huggingface.co/jesdga/Qwen4-35B-A3B-Basalt>

**Caveats:**

- Publishers use different evaluation suites. Unsloth reports KLD across 11 sets plus GSM8K/MATH-500/CRUXEval-O/MMLU-Pro; GSQ‑RCO reports five benchmarks; Strata reports top‑1/KLD; Basalt reports a 417-conversation suite.
- Sizes are decimal GB from file listings; GiB conversions differ by ~7%.
- “Resident” excludes KV cache. Qwen4 KV cache is about **10,560 bytes/token**; 32K context ≈ 0.32 GB, 128K ≈ 1.3 GB, 1M ≈ 10 GB.
- Speed numbers are hardware- and build-dependent. Use `llama-bench` on your own machine.
