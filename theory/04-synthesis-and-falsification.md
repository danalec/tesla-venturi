# 04 — Hybrid Synthesis and Falsification Protocol

> **Scientific principle:** An engineering theory is useful only if it (1) composes cleanly with existing tools, (2) states explicitly where it **must not** be used, and (3) defines experiments capable of **refuting** it.

---

## 1. Dialectical Synthesis: The Hybrid Tesla–Venturi Engine

**Tesla Valve** and **Venturi** are not rivals; they are the two orthogonal axes of the query plan:

- **Horizontal Axis (Tesla Valve):** discards whole records/blocks via byte signatures (`JsonMask`, `NibblePrefilter`, `JsonSig512`).
- **Vertical Axis (Venturi):** discards fields/subtrees and replaces parsing with typed vectorized execution (`Stage-1` $\to$ `ColumnBatch` / *Shredded Stripes* + *Zone Maps*).

### The Concrete Bridge Inside a *Stripe*
In Venturi Tier 2, not every column is numeric or low-cardinality. An error-message column (`"/msg": "disk timeout on nvme0"`) or `_residual` contains high-entropy free text where `(min, max)` zone maps cannot prune mid-string substrings.

That is precisely where the **Tesla Valve re-enters inside Venturi**:
- `RawStr` and `_residual` columns carry a `JsonSig512` per stripe (or column sub-block) and run `JsonMask` strictly over `RawStr` cells of surviving stripes.
- Venturi first prunes stripes via **numeric/dictionary Zone Maps** (`code >= 500`, `ts BETWEEN t1 AND t2`); Tesla then prunes free text inside surviving stripes (`"nvme0" | "checksum"`).

### Unified Decision Matrix (12 Canonical Workloads)

Extends the matrix from Section 3 of [`tesla-valve-insights-and-next-version-plan.md`](https://github.com/danalec/tanukijson):

| # | Workload / Query Pattern | Winner | Recommended Path | Why? |
|---:|---|---|---|---|
| **1** | Compact NDJSON, 1-shot, canonical literal $\ge 4\text{ B}$, selectivity $s < 10\%$ | **Tesla Stateless** | `JsonMask` + `Ondemand` / `count_decided_lines` | `46–59 GB/s` (exploratory; `74–119 GB/s` MT in monograph) without full Stage 1; build $= 0$. |
| **2** | Cold-disk NDJSON, repeated free-text queries, clustered | **Tesla `.tvj` Clustered** | `PackBuilder::add_ndjson_clustered` + `parallel_pack_block_query_any` | `> 98%` pruning on `64 KiB` blocks, `233 GB/s` exploratory (`551–590 GB/s` 1T in monograph). |
| **3** | Large docs ($\ge 16\text{ KiB}$), rare literal search in free text | **Tesla `.tvj` Per-Doc** | `PackBuilder::add_document` + `parallel_pack_query_any` | `93–96 B` `DocLoc`/`DocMeta` is $< 0.6\%$ of doc; `MAX_EXTENT_GAP` skips gaps. |
| **4** | **Rare uniform hits ($1/200$)** in short unclustered NDJSON | **Venturi Tier 2** | *Shredded Stripes* (`DictStr` + *late materialization*) | Reads `< 1%` of bytes without reordering rows; `.tvj` reads `99.9%`. |
| **5** | **Dense scan ($s > 15\%\text{–}25\%$) or aggregation (`SUM`/`AVG`/`HIST` at $100\%$)** | **Venturi Tier 1 / Tier 2** | `Stage-1` $\to$ `ColumnBatch` SoA (1-shot) or Stripes | No per-row branch; contiguous SIMD vectorization. |
| **6** | **Numeric/range/negation predicates or tokens `< 4 B`** (`latency > 8900`, `code != 200`, `"ok"`) | **Venturi Tier 1 / Tier 2** | `ColumnBatch` or `(min, max)` *Zone Maps* + `DictStr` | Tesla `build_query512` cannot model intervals or `< 4 B`. |
| **7** | **Pretty-printed JSON, free whitespace, `\uXXXX`, or homonymous nested keys** | **Venturi Tier 1** | `Stage-1` (`json_scan`) + Depth Automaton + `M_esc` gate | Immune to whitespace, escapes, and string/sub-object collisions. |
| **8** | **Single giant JSON document (`10–100+ MB`)** with few projected fields | **Venturi Tier 1** | *Subtree Vaulting* (`popcnt(M_open/M_close)`) | Jumps whole subtrees in 64 B steps without Stage-2 parsing. |
| **9** | **Continuously mutated (*append-only*) logs with repeated reads** | **Venturi Tier 2** | Hot tail (Tier 1) + incrementally sealed stripes | No offline pack rebuild; immediate visibility. |
| **10** | **Mixed workload:** typed filter (`ts`, `status`) + substring search in `msg` | **Hybrid Venturi + Tesla** | *Zone Map* + `DictStr` (Venturi) $\to$ `JsonSig512`/`JsonMask` on `RawStr` (Tesla) | Combines exact typed pruning with 4-gram free-text pruning. |
| **11** | **Single small payload (`< 64 KiB`)** with 1–2 pointer lookups | **Core `tanukijson`** | `LazyOndemand::at_pointer` | Lower fixed latency without setting up `ColumnBatch` or catalog. |
| **12** | **Full DOM reconstruction** (100% keys, arbitrary order) | **Core `tanukijson`** | `parse_tape_into` or `parse` / `Arena` | $V_c \to 1$; no vertical projection to exploit. |

---

## 2. Honest Limits: Where Venturi MUST Lose

An honest antithesis declares its own anti-patterns. Venturi **must stand down** in the following scenarios:

1. **Ultra-Wide Schema Chaos (Column Explosion):**
   If every record carries dozens of fresh keys or UUIDs as key names (`{"req_9a8f1": 1, "req_3b2c9": 2}`), promoting keys explodes the catalog with $V_c \to 1$. Although `_residual` preserves correctness, inspecting and routing keys costs more than direct `parse_tape_into`.
2. **Hyper-Selective Ad-Hoc Substring Search in Compact NDJSON ($s < 0.01$):**
   Finding `"incident":"sev1-nvme"` in `51.21 MB` of compact NDJSON in RAM lets stateless `JsonMask` discard lines without running Stage-1 carry-less XOR at all. A full Stage-1 structural projector **should not** compete in that regime when $s \ll 0.05$ and layout is canonical.
3. **Tiny One-Shot Payloads (`< 64 KiB`):**
   Initializing a `ColumnBatch` (or opening stripe catalogs) costs more than running `LazyOndemand` or `parse_tape_into` directly on an API payload.
4. **Full Projection ($V_c \approx 1$) with Heterogeneous Types in 100% of Fields:**
   When every query reads every column and nearly all promote to `Mixed`/`_residual`, SoA transposition is pure extra work before emitting the same JSON.

---

## 3. Experimental Validation and Falsification Protocol

Before promoting Venturi code into production (as a sibling module inside `tanukijson` or a separate crate over `tanukijson::json_scan`), the design had to survive **6 falsifiable experiments** on bare-metal hardware using the same ablation discipline as `rgx` / `tanukijson`:

### 3.1 The 6 Corpora and Refutation Criteria

| Experiment | Corpus / Query | Competing Baseline | Pass Criterion | Falsification Criterion (Fail) |
|---|---|---|---|---|
| **E1 — Uniform `1/200`** | `400,000` NDJSON lines (`51.21 MB`), uniform `status == "error"`, no clustering | Tesla `.tvj` `Block-64K` (`1.45 ms` exploratory, `51.20 MB` read) and `JsonMask` (`0.97 ms`) | Venturi Tier 2 reads **$< 1\text{ MB}$** (`< 2%` I/O) and finishes **`< 0.50 ms`** in warm RAM ($> 10\times$ cold disk) | If bytes read $> 5\text{ MB}$ or latency $\ge$ `JsonMask` from dict/catalog overhead |
| **E2 — Dense Scan & Aggregation** | Same corpus, $s = 30\%$ and $s = 100\%$: `SUM(latency), COUNT() WHERE code != 200` | `Tape` 16T (`7.25 ms`) and `JsonMask` + `Ondemand` (`> 7 ms` at $s > 25\%$) | Venturi Tier 1 **$\le 2.5\text{ ms}$** ($\eta_L$ close to Stage 1 + SIMD SoA), $> 2.5\times$ faster than `Tape` | If Stage 1 + automaton + SoA transposition ties or loses to `parse_tape_into` |
| **E3 — Syntax Immunity** | Same payload *pretty-printed* + spaced `:` + `\u006fr` + homonymous keys in `"payload":"..."` | `JsonMask` (semantic fail) vs. `Tape` / `Ondemand` (correct, slower) | **Zero** FPs and **zero** FNs vs. `Tape`, keeping $\ge 2\times$ edge over `Tape` | Any divergence against `Tape` (RFC 8259 violation) or `M_esc` hurting pure ASCII |
| **E4 — Single Giant Document** | 1 single `100 MB` JSON (`36.39 MB` in monograph run), projecting 3 top fields and 1 subfield | `LazyOndemand::at_pointer` and `parse_tape_into` | *Subtree Vaulting* skips $> 90\%$ of payload near `json_scan` speed, $\ge 3\times$ vs. `parse_tape_into` | If `popcnt` + Stage-1 state transition fails to beat scalar/`Ondemand` skipping |
| **E5 — *Lazy Cracking* ($Q^*$)** | Raw file (`512 MB` spec; `46.40 MB` in monograph run), sequence of 5 queries touching 2 cols each | `.tvj` build + query vs. unindexed `Tape` | Query 1 $\le 1.25\times$ `Tape`/Tier 1; Queries 2–5 drop to columnar speed ($Q^* \le 3$) | If sidecar materialization on Query 1 exceeds $2\times$ scan cost or fragments excessively |
| **E6 — Mutable Hot Tail** | Continuous appends (`+10,000` rows/s) with concurrent reads | `StreamParser` / `parallel_ndjson_slice` | Exact parity between sealed stripes and hot tail, sub-millisecond read latency | If sync/sealing stalls visibly or disagrees with full scan counts |

### 3.2 Mandatory Ablation Toggles

No optimization in this specification may be declared a win without isolated runtime/compile-time ablation:

1. `VENTURI_ABLATE_SOA=1`: replaces SoA `ColumnBatch` with row-by-row materialization (isolates *AoS vs. SoA* from Stage 1 alone).
2. `VENTURI_ABLATE_VAULT=1`: disables `popcnt` skipping in Stage 3 (isolates real *Subtree Vaulting* gains on giant documents).
3. `VENTURI_ABLATE_ZONEMAP=1`: forces reading every stripe column without `(min, max)`/dict pruning (isolates true *Zone Map* value).
4. `VENTURI_ABLATE_ESC_GATE=1`: forces escape validation/unescaping on every string even when `M_esc == 0` (isolates the lazy-gate gain).

---

## Conclusion

If the **Tesla Valve** proves that *"never parse what can be rejected in raw bytes"* achieves tens to hundreds of GB/s in the sparse, immutable regime, **Venturi** establishes the complementary proposition: *"when the flow must pass, never materialize or branch on what was not projected — and never depend on physical row order"* — closing the design space for high-speed JSON queries.
