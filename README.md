# The Tesla-Venturi Duality: Diodic Prefiltering and Laminar Vertical Projection for High-Throughput JSON Queries

Preprint — not peer reviewed; comments welcome.

**Author.** Dan Alec Yamaguchi (Independent Researcher)
ORCID [0009-0002-9725-7779](https://orcid.org/0009-0002-9725-7779) · danalec@gmail.com

**Preprint.** Hosted on Zenodo as a 2026 preprint.
DOI [10.5281/zenodo.25135908](https://doi.org/10.5281/zenodo.25135908)

**Companion Paper (Tesla Valve / `rgx-tv`).**
DOI [10.5281/zenodo.23453407](https://doi.org/10.5281/zenodo.23453407) · [zenodo.org/records/23453407](https://zenodo.org/records/23453407)

**Repository.** [github.com/danalec/tesla-venturi](https://github.com/danalec/tesla-venturi) — LaTeX source, Lean 4 proofs, and bare-metal benchmark transcripts.

**Code.** [github.com/danalec/tanukijson](https://github.com/danalec/tanukijson) (current release `v0.9.0+`, dual-licensed `AGPL-3.0-only` + commercial; paper benchmarks captured on the `v0.3.1` snapshot) — the zero-third-party-dependency SIMD JSON engine implementing both the horizontal Tesla Valve layer and the vertical Venturi engine measured throughout this paper.

---

## Abstract

High-throughput JSON query engines face two symmetric performance ceilings.
On selective, canonical NDJSON streams, horizontal raw-byte prefilters inspired by
Nikola Tesla's valvular conduit — implemented in `tanukijson::tesla`
(`NibblePrefilter`, `JsonMask`, `AndMask`, `JsonSig512`, and `.tnkp`/`.tvj`
binary packs) — discard non-matching records prior to RFC 8259 parsing with zero
false negatives, reaching 114.18–119.30 GB/s multi-threaded on Windows 11
(Ryzen 9 7950X3D) and 73.86 GB/s on CachyOS (Ryzen 7 255), and 589.93 GB/s
(Windows 11) / 550.92 GB/s (CachyOS) on single-threaded clustered 64 KiB pack
stores. Yet the same measurements expose a symmetric failure envelope: per-document
manifest metadata (`96 B/doc` in v2, `93 B/doc` in v1) inflates a 400,000-record
(51.21 MB) manifest to 38.40 MB (75% of payload), uniform `1/200` hit dispersion
keeps 781 of 782 unclustered 64 KiB blocks hot (51.20 MB read), dense
selectivities ($s > 15\%\text{–}35\%$) saturate per-record parsing callbacks, and
raw-byte filters cannot natively evaluate pretty-printed JSON, `\uXXXX`
escapes, typed range predicates, or subtree skipping inside a single giant
document.

We formalize this boundary as the **Tesla–Venturi duality** and evaluate both
implemented layers in `tanukijson v0.3.1`: the horizontal Tesla Valve (`tesla`)
and the vertical **Venturi** engine (`venturi`), comprising a stateless
register-tier **Laminar Structural Projector** (`Stage 1` `SlimBitmasks` $\to$
RFC 6901 `ProjectionPlan` $\to$ BMI2/`popcnt` Subtree Vaulting $\to$ L1/L2
`ColumnBatch` SoA) and a persistent **Shredded Stripes** tier (v2 `.tvs`/`.tvc`
stripes with `FOR`/`DELTA`/`RLE`/`INT_DICT` encodings, 512-bit Bloom /
`JsonSig512` `ZoneMap`s, lossless `_residual` fallback, append-only hot tail,
and Lazy Cracking). Across bare-metal Windows 11 and CachyOS, Venturi Tier 2
cuts uniform `1/200` read volume from 46.40 MB (100.0%) to **0.05 MB (0.11%)**
with 0.01–0.02 ms query latency (reaching 2,563.38 GB/s vs `simdjson` 16T on
Windows and 216.14 GB/s on CachyOS), Tier 1 multi-threaded `SUM` reaches
**33.98 GB/s** (`5.03×` over `simdjson` threaded On-Demand on Windows), and
Subtree Vaulting accelerates a 36.39 MB single giant document by **4.04×** on
Windows (`1.87×` on CachyOS). Core nibble-cover exactness, disjunctive 4-gram
soundness, subtree-vaulting safety, and vertical permutation invariance are
machine-checked in Lean 4 with zero `sorry` and no Mathlib dependency.

**Keywords.** JSON, SIMD, NDJSON, Tesla valve, Venturi tube, prefiltering,
columnar storage, zone maps, Lean 4, AVX-512.

## What the physics is doing here

Both the **Tesla valve** (1920) and the **Venturi tube** (1797) serve strictly
as *architectural metaphors* for flow geometry — never as physical models or
predictors of silicon throughput. Tesla's valvular conduit names horizontal
asymmetry (*diodicity* $D_i = N_{\text{raw}}/N_{\text{admitted}}$): blocking
noise early without moving parts. Venturi's convergent throat names vertical
contraction ($V_c = W/w_{\text{active}}$): accelerating laminar flow through a
narrower cross-section when most records must pass. Every quantitative claim
rests on bare-metal host-tagged measurements (Windows 11 and CachyOS, zero WSL2)
and isolated runtime ablations.

## Repository contents

| File | What it is |
|---|---|
| `tesla-venturi.tex` | Canonical 35-page single-source LaTeX monograph (13 sections + 3 appendices: the full diodic Tesla framework and Venturi engine at `v0.3.1`, plus the `v0.9.0` Zen 4 addendum in Appendix C) |
| `tesla-venturi.pdf` | Rendered preprint PDF (35 pages, clean build) |
| `lean/` | Core Lean 4.35.0 proofs (`NibbleCover`, `DisjunctivePrune`, `SubtreeVault`, `PermutationInvariance` — 17 theorems) |
| `artifacts/` | Native Windows 11 and CachyOS benchmark/ablation transcripts and `INDEX.md` (zero WSL2 runs) |
| `theory/` | Venturi design & falsification notes in English (`README.md`, `01`–`04`), absorbed from the standalone `venturi` folder |
| `LICENSE` | GNU AGPL-3.0-only (`AGPL-3.0-only`) verbatim license text |
| `LICENSE-COMMERCIAL.md` | Dual-licensing overview (AGPL-3.0-only + commercial license; CC BY 4.0 note for manuscript prose) |
| `CITATION.cff` | Machine-readable citation metadata (CFF 1.2.0) |
| `.zenodo.json` | Zenodo metadata descriptor (DOI, creators, keywords, AGPL-3.0-only license, related works) |

## Structure overview

1. **Introduction & Claims (§1):** Dual parsing/dispersion ceilings, candidate explosion, contributions, and falsifiable claims table.
2. **Multiscale Cost Model & Duality (§2–§3):** Two-term transport laws, scale separation (`1 + \rho`), continuum/queueing demarcation (`WorkerPool`, `BoundedFilePool`), 10-axis Tesla–Venturi duality, and 7 cross-host predictions vs. bare-metal measurements.
3. **Mathematical Foundations (§4 & App. B):** Hermetic in-slice JSON equivalence, coupled Amdahl diodicity, mutation break-even $Q^*(\mu)$, abstract-interpretation candidate suppression, and 17 core Lean 4 theorems.
4. **Storage, Microarchitectural Tier & I/O (§5–§7):** Binary formats (`JTKTVP01`/`JTKTVM02` SoA packs & `TNKVS002`/`TNKVC002` shredded stripes), OR-of-ANDs `JsonMask`, `JsonSig512`, Venturi Tier 1 projector, memory-mapping vs. coalesced buffered streaming, and opt-in `with_verify_crc`.
5. **Evaluation, Phase Boundaries & Design Calculus (§8–§13):** Dual-host bare-metal benchmarks vs. `simdjson`, runtime ablations, $Q^*$ break-even & $(Q,s)$ phase diagrams, the 5-question design calculus worked across four `tanukijson` subsystems, and core code listings (App. A).
6. **`v0.9.0` Addendum (Prop. 2 & App. C):** Sound pre-Rule-0 `TeslaDocReject` proposition (prose proof), `SharedBigram23`, AVX-512BW JSONC stripping, late-strip NDJSON write clock-gating, `tanukijson::codec`, and CachyOS Zen 4 A/B + `simdjson` tables (`v0.9.0`).

## Subsequent engine evolution (`tanukijson v0.9.0+`)

The archived transcripts in `artifacts/` and primary dual-host tables in §8
remain strictly pinned to the measured `v0.3.1` snapshot (`494d19b`).
Appendix C of `tesla-venturi.pdf` summarizes the subsequent `tanukijson v0.9.0`
extensions (dual-licensed `AGPL-3.0-only` + commercial) — pre-Rule-0
`TeslaDocReject` document rejection, `SharedBigram23` 2–3-literal SIMD
scanning, AVX-512BW `strip_jsonc_in_place`, and late-strip JSONC NDJSON
execution — alongside single-host CachyOS Zen 4 measurements copied verbatim
from [`tanukijson/docs/benchmarks.md` (`v0.9.0`)](https://github.com/danalec/tanukijson/blob/v0.9.0/docs/benchmarks.md).

## Building

```sh
pdflatex.exe -interaction=nonstopmode tesla-venturi.tex   # x3: the first two settle
```

Verify the Lean 4 proofs (`lean/lean-toolchain` = `leanprover/lean4:v4.35.0`):

```sh
cd lean && lake build
```

## Citation

```bibtex
@misc{yamaguchi2026teslaventuri,
  author    = {Yamaguchi, Dan Alec},
  title     = {The Tesla-Venturi Duality: Diodic Prefiltering and Laminar
               Vertical Projection for High-Throughput JSON Queries},
  year      = {2026},
  doi       = {10.5281/zenodo.25135908},
  publisher = {Zenodo},
  url       = {https://doi.org/10.5281/zenodo.25135908},
  note      = {Preprint; code at https://github.com/danalec/tanukijson}
}
```

## License

Authorial code, Lean 4 proofs (`lean/`), benchmark transcripts (`artifacts/`),
and `tanukijson` code excerpts in this repository are dual-licensed under
[**AGPL-3.0-only**](LICENSE) for open-source use or a separate
[**commercial license**](LICENSE-COMMERCIAL.md) (contact `danalec@gmail.com`),
matching `tanukijson` at [github.com/danalec/tanukijson](https://github.com/danalec/tanukijson).
For scholarly circulation, the manuscript prose and figures (`tesla-venturi.tex`
and `tesla-venturi.pdf`) may also be shared and adapted with attribution under
CC BY 4.0 (see [`LICENSE-COMMERCIAL.md`](LICENSE-COMMERCIAL.md)).
