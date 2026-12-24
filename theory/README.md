# Venturi — Design and Falsification Notes

> **Note:** These documents preserve the original conceptual design specification
> that motivated `tanukijson::venturi` and the full monograph
> ([`../tesla-venturi.pdf`](../tesla-venturi.pdf) · [`../README.md`](../README.md)).
> For the final bare-metal measurements (Windows 11 + CachyOS Linux, zero WSL2)
> and the 17 machine-checked Lean 4 theorems, see [`../artifacts/INDEX.md`](../artifacts/INDEX.md)
> and [`../lean/`](../lean/).

**The Antithetical Architecture to the Tesla Valve for Dense, Dispersed, and Semi-Structured Flows.**

> *In fluid mechanics, a Tesla valve blocks flow through internal turbulence; a Venturi tube constricts the cross-section to accelerate laminar flow.*

---

## 1. Thesis vs. Antithesis

The **Tesla Valve** architecture (`rgx` and `tanukijson::tesla`) excels in the **sparse, lexical, and immutable** regime: when 95%–99.9% of records are noise and the predicate is a raw literal of 4+ bytes, a fixed bitmask geometry (`JsonMask`, `NibblePrefilter`, `JsonSig512`) discards almost everything at memory bandwidth before any parser touches the data. Its primary figure of merit is **Diodicity**:

$$D_i = \frac{N_{\text{raw}}}{N_{\text{admitted}}}$$

The **Venturi** design arises from the empirical observation that this same bet has a **symmetric failure envelope** (documented in [`tanukijson/notes/tesla-valve-insights-and-next-version-plan.md`](https://github.com/danalec/tanukijson)):

- When hits are **dense** ($s > 15\%\text{–}25\%$) or **aggregated** ($100\%$), there is nothing left to reject;
- When rare hits ($1/200$) are **uniformly dispersed** without clustering, $64\text{ KiB}$ blocks stay hot (`781/782` blocks read) and I/O pruning vanishes;
- When records are **short** (`~128 B`), per-document metadata (`DocLoc = 93 B` in v1; `96 B` in v2) grows to `73%–75%` of the payload and decoding the manifest costs more than a full parallel parse;
- When JSON uses **free formatting** (*pretty-print*, spaces around `:`), **escapes** (`\uXXXX`), **nesting with homonymous keys**, or **typed predicates** (`latency > 8900`, `code != 200`, literals `< 4 B`), raw-byte filters fail or require fallback;
- When dealing with a **single giant document** or **continuously mutated logs**, the offline `.tvj` index either does not apply or demands periodic rebuilds ($Q^* \approx 465\text{–}540$ queries in warm RAM in the exploratory measurement).

**Venturi inverts the axis of the problem.** Rather than betting on *horizontal rejection of documents*, the Venturi architecture assumes that **the entire stream (or uniformly dispersed hits) flows through the engine** and cuts cost by narrowing the **vertical cross-section** — projecting only the required paths and columns over Stage-1 structural indices and typed columnar layouts (*Structure of Arrays* / *Shredded Stripes*).

By analogy to the continuity equation for laminar flow ($A_1 v_1 = A_2 v_2$), read acceleration comes from the **Vertical Contraction Factor**:

$$V_c = \frac{W}{w_{\text{active}}}$$

where $W$ is the mean width of a raw JSON record and $w_{\text{active}}$ is the effective width of the projected and evaluated fields.

---

## 2. Where the Analogy Comes From, and Where It Stops

Following the discipline of [`rgx-core/examples/diodicity.rs`](https://github.com/danalec/rgx):

- **Where the name comes from:** Giovanni Battista Venturi (1797) described the gradual constriction of a conduit where mass conservation requires velocity to rise in the throat without inducing turbulent boundary-layer separation.
- **Where the analogy ends:** Bytes in RAM and blocks on NVMe are not incompressible fluids and do not obey the Navier–Stokes equations. The Venturi tube neither models nor proves anything about the machine; it serves strictly to name the **geometric shape of the work**:
  1. **Register tier (Tier 1):** the throat is Stage-1 structural projection directly into typed SoA vectors sized for L1/L2, eliminating per-row branches (*branch-free*) and skipping irrelevant subtrees via bit-depth popcounts.
  2. **Storage tier (Tier 2):** the throat is selective sub-column reading (*late materialization* + *zone maps* + *lazy cracking*), allowing a uniformly dispersed `1/200` filter to read `< 1%` of disk bytes **without requiring prior physical reordering or clustering**.

Wherever the metaphor diverges from measured hardware numbers, **the measured numbers are the only truth**.

---

## 3. Two-Tier Architecture (Symmetric Mirror of Tesla)

Just as `tanukijson::tesla` splits into a stateless SIMD tier and a persistent on-disk tier (`.tvj`), the Venturi theory is organized into two tiers compatible with `#![no_std]` + `alloc` and zero external dependencies:

| Tier | Antithesis of | Core Mechanism | Dominant Regime | Build Cost / $Q^*$ |
|---|---|---|---|---|
| **Tier 1 — Register Tier**<br>Laminar Structural Projector | `JsonMask`, `NibblePrefilter`, `parallel_ndjson_mask_slice` | Stage-1 bitmasks (`json_scan`) $\to$ bit-depth path automaton $\to$ *Subtree Vaulting* $\to$ L1/L2 `ColumnBatch` SoA | Dense scans ($> 15\%$), aggregations, *pretty-print*, `\uXXXX`, numeric/negation predicates, single giant document | **$0$** ($Q^* = 1$, pure streaming) |
| **Tier 2 — Storage Tier**<br>*Shredded Stripes* & *Lazy Cracking* | `PackBuilder`, `.tvj`, `DocLoc`, `JsonSig512` | Columnar *stripes* ($4{,}096\text{–}65{,}536$ rows) + typed *Zone Maps* + lossless `_residual` column + append-only hot tail | Repeated queries under uniform dispersion (`1/200`), range/low-cardinality filters, mutable logs | **$O(\text{accessed})$** via *Lazy Cracking* ($Q^* \approx 1\text{–}3$) |

---

## 4. Theory Map

1. [**01 — Foundations and Duality**](./01-foundations-and-duality.md): The empirical failure envelope of the Tesla Valve, the 10 inversion axes, formal metrics ($V_c$, $\eta_L$, $P_{\text{hot}}$, $\mu$), and the analytical phase-transition surface.
2. [**02 — Register Tier: The Laminar Structural Projector**](./02-register-tier-laminar-projector.md): Why row-by-row closures saturate on dense flows; the 4 SIMD Venturi stages (`Stage-1` $\to$ depth automaton $\to$ *Subtree Vaulting* $\to$ `ColumnBatch` SoA + lazy escape gate).
3. [**03 — Storage Tier: *Shredded Stripes*, *Zone Maps*, and *Lazy Cracking***](./03-storage-tier-shredded-stripes.md): The uniform-dispersion theorem, stripe geometry, lossless type-promotion lattice with `_residual`, append-only hot tail, and integrity invariants.
4. [**04 — Hybrid Synthesis and Falsification Protocol**](./04-synthesis-and-falsification.md): How Tesla Valve and Venturi compose into an orthogonal 2D engine, unified decision matrix (12 workloads), where Venturi **must lose**, and an experimental plan with refutable hypotheses.

---

## 5. Implementation, Formal Proofs, and Monograph

The theory specified in these four documents is implemented end-to-end in [`tanukijson`](https://github.com/danalec/tanukijson) (`tanukijson::tesla` + `tanukijson::venturi`) and [`rgx`](https://github.com/danalec/rgx), formalized with 17 machine-checked Lean 4 theorems, and evaluated on bare metal (Windows 11 + CachyOS Linux, zero WSL2) in the full monograph [`tesla-venturi`](../README.md) (DOI [`10.5281/zenodo.25135908`](https://doi.org/10.5281/zenodo.25135908)).

## 6. License

Authorial code, excerpts, and technical specifications associated with `tanukijson` and `rgx` are dual-licensed under **[AGPL-3.0-only](../LICENSE)** (open-source use) or a **[commercial license](../LICENSE-COMMERCIAL.md)** (`danalec@gmail.com`). The expository prose may also be shared and adapted with attribution under CC BY 4.0.
