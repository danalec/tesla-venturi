# 01 — Foundations and Duality: From the Tesla Valve to the Venturi Tube

> **Summary:** This document formalizes the theoretical inversion between the **Tesla Valve** architecture (`rgx` / `tanukijson::tesla`) and the **Venturi** architecture, anchoring every definition in empirical observations collected in [`tanukijson`](https://github.com/danalec/tanukijson) and [`rgx`](https://github.com/danalec/rgx).

---

## 1. Empirical Origin: The Tesla Valve Failure Envelope

The initial exploratory measurements that motivated this design (**AMD Ryzen 9 7950X3D, 16 threads, AVX-512**; subsequently re-run and expanded exclusively on bare-metal Windows 11 + CachyOS Linux, zero WSL2, in the [`tesla-venturi`](../README.md) monograph) over a `400,000`-record NDJSON corpus (`51.21 MB`, $\bar{r} \approx 128\text{ B/line}$, `2,000` hits at $1/200$), together with experiments in `rgx 0.1.18` / `0.1.19`, pin down the exact boundaries where the diodic model loses efficiency:

1. **Per-Document Metadata Blowup on Short Records:**
   - In v1 `.tvj` per-doc mode (`PackBuilder::add_ndjson`), each `DocLoc` consumes a fixed `93 B` (`doc_id: 8`, `pack_id: 4`, `offset: 8`, `length: 8`, `flags: 1`, `ngram: 64`).
   - For $\bar{r} \approx 128\text{ B}$, `manifest.tvm` expands to **`37.20 MB`** (`~73%` of the raw corpus), and `Manifest::decode` alone takes **`15.80 ms`** — **$2.2\times$ slower** than a full parallel `Tape` parse (`7.25 ms` on 16T) and **$18\times$ slower** than `JsonMask::count_decided_lines` (`0.87 ms`).
2. **Pruning Collapse Under Uniform Dispersion (Unclustered `Block-64K`):**
   - With uniform $1/200$ hits (`1` hit every `~25 KB`), hit spacing falls below `MAX_EXTENT_GAP` (`64 KiB`).
   - In per-doc mode, `cut_units` cannot open holes between hits and reads **`49.57 MB` of `51.21 MB`** (`96.8%`).
   - In `Block-64K` mode (`782` blocks), the 512-bit signature (`JsonSig512`) stays active in nearly every block: it prunes only **`1/782`** (`51.20 MB` read), trailing stateless `JsonMask` (`1.45 ms` vs. `0.97–1.09 ms`).
   - In the analogous `rgx 0.1.19` test (`many_files`, `10,000` text/source files, `76.94 MiB`), even after cutting `map` to `0.7 ms`, `--tv` took **`33.15 ms`** (`manifest = 17.8 ms`) versus **`11.04 ms`** for direct scanning (`--engine rgx`).
3. **Fixed Build Cost and High Break-Even ($Q^*$):**
   - Building `.tvj` single-threaded took `388–447 ms` for `51.21 MB`. Even with batched parallel builds, `Clustered-64K` `.tvj` (`0.22 ms` vs. `0.97–1.09 ms` for `JsonMask` in warm RAM) required **$Q^* \approx 465\text{–}540$ repeated queries** to pay back in warm page cache, and remained **immutable per pack** (ill-suited to continuous append logs).
4. **Structural and Semantic Blind Spots on Raw Bytes:**
   - `JsonMask`, `NibblePrefilter`, and `JsonSig512` operate on raw UTF-8 bytes:
     - **False negatives** on *pretty-print*, arbitrary whitespace (`"status" : "error"`), or JSON escapes (`"err\u006fr"`).
     - **False positives** from nesting or escaped inner strings (`"payload":"{\"status\":\"error\"}"`).
     - **Incompatibility** with tokens `< 4 B` in `build_query512`, negations (`!=`), range predicates (`latency > 8900`), dense aggregations ($s > 0.25$), and partial skipping inside a **single giant JSON document**.

The conclusion is not that the Tesla Valve is flawed — it reaches **`46–59 GB/s`** stateless and **`233 GB/s`** on clustered `.tvj` in the exploratory run (and **`73.86–119.30 GB/s`** MT / **`550.92–589.93 GB/s`** 1T clustered on bare metal in the monograph). The conclusion is that these failure modes form a **coherent dual domain** demanding an orthogonal architecture.

---

## 2. Formalizing the Duality (Thesis vs. Antithesis)

| Architectural Axis | **Tesla Valve (Thesis)** | **Venturi (Antithesis)** |
|---|---|---|
| **1. Core bet** | **Reject early:** 95–99.9% of records are noise; choke before the parser | **Narrow the throat:** 15–100% of records (or dispersed hits) pass; pay only for active columns |
| **2. Pruning axis** | **Horizontal** (drops whole lines, docs, or `64 KiB` blocks) | **Vertical** (projects active paths/columns + per-column *zone maps*) |
| **3. Predicate domain** | Exact literals $\ge 4\text{ B}$ and byte-pattern disjunctions (`OR`) | Typed comparisons (`>`, `<`, `!=`, `BETWEEN`), low cardinality (`< 4 B`), `IS NULL`, aggregations (`SUM`/`AVG`/`HIST`) |
| **4. Execution substrate** | Raw UTF-8 bytes (`JsonMask`, `NibblePrefilter`, `JsonSig512`) | **Stage-1** structural masks (`json_scan`: quotes, escapes, `{}[]:,`) |
| **5. Syntax immunity** | Assumes compact canonical layout; no whitespace/escape normalization | **Exact by construction** (RFC 8259): immune to *pretty-print*, `\uXXXX`, and homonymous nested keys |
| **6. Metadata scale** | $O(N_{\text{docs}})$ in per-doc mode (`93 B/doc` v1; `96 B/doc` v2) | $O(N_{\text{stripes}} \times C)$ per stripe of `4,096–65,536` rows (`~16–32 B/col/stripe`) |
| **7. Uniform dispersion ($1/200$)** | Requires prior physical *reclustering* to isolate hot blocks | **Row-permutation invariant:** columnar read touches $1/V_c$ regardless of row order |
| **8. Lifecycle & $Q^*$** | Immutable offline pack; amortizes over tens or hundreds of cold queries | **Zero-build** in Tier 1 ($Q^* = 1$); hot tail + *lazy cracking* in Tier 2 ($Q^* \approx 1\text{–}3$) |
| **9. Memory model** | Per-surviving-row *callback* (`Fn(&str, &mut ParserScratch)`) | L1/L2-sized **SoA** batches (*Structure of Arrays*, `1,024–4,096` rows) + bitmask selection |
| **10. Single giant document** | Out of scope ("NO" in the decision matrix) | **Natively supported:** skips irrelevant subtrees via bit-depth popcounts over Stage 1 |

---

## 3. Core Metrics of the Venturi Theory

In the Tesla Valve, the filter's figure of merit is **Diodicity**:

$$D_i = \frac{N_{\text{raw}}}{N_{\text{admitted}}} \ge 1$$

As $s = N_{\text{admitted}} / N_{\text{raw}}$ grows ($s \to 0.25\text{–}1.0$), $D_i \to 1$: the valve loses asymmetry and becomes pure parasitic drag in series with the parser.

The Venturi theory replaces $D_i$ with **four measurable quantities**:

### 3.1 Vertical Contraction Factor ($V_c$)
Inspired by the area ratio in the continuity equation ($A_1 / A_2$):

$$V_c = \frac{W}{w_{\text{active}}}$$

- $W$: mean raw record width in bytes (or total width of a single document).
- $w_{\text{active}}$: effective sum of bytes read/decoded across filter and projection columns (including *late materialization* for surviving rows only).

*Example:* in an NDJSON stream with $W = 128\text{ B}$ where a query filters on `status` (`1 B` dictionary code) and sums `latency_us` (`8 B`), $w_{\text{active}} = 9\text{ B} \implies V_c \approx 14.2\times$. On wide logs ($W = 1\text{ KiB}$), $V_c$ exceeds $100\times$.

### 3.2 Laminar Efficiency ($\eta_L$)
Measures how close to streaming memory bandwidth the engine remains after vertical constriction:

$$\eta_L = \frac{B_{\text{active}} / \text{BW}_{\text{mem}}}{T_{\text{actual}}} \in (0, 1]$$

where $B_{\text{active}}$ is the byte volume actually touched in the projected columns and $\text{BW}_{\text{mem}}$ is sequential read bandwidth measured on the same host. Unpredictable per-row branches or per-document allocations collapse $\eta_L \ll 0.1$; L1/L2-resident SoA vectors with branchless loops keep $\eta_L$ high even at $s = 1.0$.

### 3.3 Block Survival Probability Under Uniform Dispersion ($P_{\text{hot}}$)
Explains mathematically why horizontal blocks collapse under uniform hits while columns do not. Let $B$ be the horizontal block size, $\bar{r}$ the mean record size, $k = \lfloor B / \bar{r} \rfloor$ records per block, and $s \in (0, 1)$ the selectivity of a uniformly distributed (i.i.d.) predicate. The probability that a block contains **at least one** true match is:

$$P_{\text{hot}}(s, k) = 1 - (1 - s)^k$$

Plugging in the exact parameters of `examples/tesla_bench.rs` ($B = 65{,}536\text{ B}$, $\bar{r} = 128\text{ B} \implies k = 512$, $s = 1/200 = 0.005$):

$$P_{\text{hot}}(0.005,\ 512) = 1 - (0.995)^{512} \approx 1 - 0.0768 = 0.9232 \quad (92.3\%)$$

Adding the false-positive rate $f_{\text{bloom}}$ of a 512-bit Bloom filter per $64\text{ KiB}$ block (which aggregates hundreds of distinct tokens) raises the fraction of blocks read to $1 - (1 - P_{\text{hot}})(1 - f_{\text{bloom}}) \approx 99.9\%$ — matching the **`781/782` blocks read (`51.20 MB` of `51.21 MB`)** observed empirically.

**Corollary (Vertical Invariance):** On a vertical partition with the same selectivity $s$ and contraction $V_c$, the byte volume read to evaluate the predicate is $N \cdot w_{\text{pred}}$ — **completely independent** of row permutation, whether $100\%$ clustered or $100\%$ uniform.

### 3.4 Metadata Overhead Ratio ($\mu$)
Ratio between index/catalog size in RAM/disk and raw payload size:

$$\mu_{\text{tv-doc}} = \frac{93}{\bar{r}}\ (\text{v1}), \qquad \mu_{\text{venturi}} = \frac{C \cdot m_{\text{col}}}{S \cdot \bar{r}}$$

For $\bar{r} = 128\text{ B}$, $S = 4{,}096$ rows per stripe, $C = 8$ columns, and $m_{\text{col}} = 32\text{ B}$ per column descriptor/*zone map*:

$$\mu_{\text{tv-doc}} = \frac{93}{128} \approx 72.66\% \qquad \text{vs.} \qquad \mu_{\text{venturi}} = \frac{8 \times 32}{4{,}096 \times 128} = \frac{256}{524{,}288} \approx 0.049\%$$

A reduction of **$\sim 1{,}488\times$** in per-record metadata overhead (for v2 `96 B/doc`, `75.0%` vs. `0.049%` gives **`1,536×`**; empirically `28.89 KB / 46.40 MB = 0.062%`, exceeding `1,200×`).

---

## 4. Analytical Cost Model and Phase Transition

For a corpus of $N$ bytes across $R = N / \bar{r}$ records and effective selectivity $s \in [0, 1]$, we compare per-query execution time $T(s)$ across the four regimes:

1. **Direct Parse (parallel `Tape` / `Ondemand`):**
   $$T_{\text{parse}}(N) \approx \frac{N}{\text{BW}_{\text{parse}}}$$
   (Exploratory reference: $\text{BW}_{\text{parse}} \approx 7.06\text{ GB/s}$ on 16T $\implies 7.25\text{ ms}$ for $51.21\text{ MB}$.)

2. **Stateless Tesla Valve (`JsonMask` + parse fallback on survivors):**
   $$T_{\text{tv-stat}}(N, s) \approx \frac{N}{\text{BW}_{\text{mask}}} + s \cdot \frac{N}{\text{BW}_{\text{verify}}}$$
   Once $s$ crosses the transition threshold $s^*$:
   $$s^* \approx \left(\frac{1}{\text{BW}_{\text{parse}}} - \frac{1}{\text{BW}_{\text{mask}}}\right) \cdot \text{BW}_{\text{verify}}$$
   the combined cost exceeds direct parsing. In practice, $s^*$ falls in **$15\%\text{–}25\%$** (matching the empirical Tesla Valve decision matrix).

3. **Persistent Tesla Valve `.tvj` (`Block-64K`):**
   $$T_{\text{tvj}}(N, s, \rho_{\text{cluster}}) \approx T_{\text{manifest}} + P_{\text{hot}}(s, k, \rho_{\text{cluster}}) \cdot \frac{N}{\text{BW}_{\text{io+mask}}} + s \cdot \frac{N}{\text{BW}_{\text{verify}}}$$
   Wins only when $\rho_{\text{cluster}}$ is high ($P_{\text{hot}} \ll 1$), $s \ll 0.05$, and $Q > Q^* = T_{\text{build}} / \Delta T$.

4. **Venturi Tier 1 (Stateless Laminar) and Tier 2 (*Shredded Stripes*):**
   - **Tier 1 (in-memory, $Q=1$):**
     $$T_{\text{ven-1}}(N, V_c) \approx \frac{N}{\text{BW}_{\text{stage1}}} + \frac{N / V_c}{\text{BW}_{\text{proj+soa}}(V_c)}$$
     Does not grow proportionally with $s$ near $s = 1.0$, because only $w_{\text{active}}$ fields are materialized.
   - **Tier 2 (on-disk, materialized stripes or *lazy cracking*):**
     $$T_{\text{ven-2}}(N, s, V_c) \approx T_{\text{zonemap}} + p_{\text{stripe}} \cdot \left(\frac{N_{\text{pred}}}{V_{\text{pred}}} + s \cdot \frac{N_{\text{proj}}}{V_{\text{proj}}}\right)$$
     where $p_{\text{stripe}} \in [0, 1]$ is the fraction of stripes not pruned by numeric or dictionary *zone maps*.

### Phase-Transition Surface

```text
Effective selectivity (s)
100% |  +---------------------------------------------------------------+
     |  |  VENTURI TIER 1 (Stateless SoA)  |   VENTURI TIER 2 (Stripes) |
     |  |  Aggregations, numeric filters,  |   Zone Maps + Columnar     |
     |  |  dense scans, pretty-print       |   (dispersion-immune)      |
 25% | -+----------------------------------+----------------------------+
     |  |  Transition zone (depends on Vc) |  Tesla loses w/o cluster   |
  5% | -+----------------------------------+----------------------------+
     |  |  TESLA STATELESS (JsonMask)      |  If clustered & cold:      |
     |  |  46-59 GB/s, 0 build, 1-shot     |    TESLA .tvj (233 GB/s)   |
     |  |  (canonical literals >= 4 B)     |  If uniform / typed:       |
     |  |                                  |    VENTURI TIER 2          |
  0% |  +----------------------------------+----------------------------+
        Q = 1 (one-shot / streaming)        Q >> 1 (disk / repeated)
```

---

## Next Step

With the duality formalized, the next document specifies how to build the throat at the register level without allocating per-row objects and without depending on JSON whitespace layout:

$\to$ [**02 — Register Tier: The Laminar Structural Projector**](./02-register-tier-laminar-projector.md)
