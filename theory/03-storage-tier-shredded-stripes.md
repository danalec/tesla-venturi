# 03 — Storage Tier: *Shredded Stripes*, *Zone Maps*, and *Lazy Cracking*

> **Antithesis of:** `PackBuilder`, `.tvj`, `DocLoc`, `Manifest`, `prune_by_ngram_any`, `cut_units`.  
> **Core problem:** How to beat `.tvj` under **uniform dispersion (`1/200`)**, **short records (`~128 B`)**, **numeric/negation predicates**, **continuous append logs**, and **low $Q^*$**, without losing JSON's schema-less nature?

---

## 1. Uniform Dispersion Theorem (Why Vertical Wins Without Clustering)

In the exploratory benchmark (`400,000` NDJSON records, `51.21 MB`, `1/200` errors uniformly distributed = `2,000` hits):

- **Tesla `.tvj` `Block-64K` (unclustered):** reads **`51.20 MB`** (`781/782` blocks). As shown in Section 3.3 of Document 01, $P_{\text{hot}}(0.005, 512) \approx 92.3\%$ (+ Bloom false positives $\approx 99.9\%$). Tesla wins only if the user pays to **physically reorder** records (`add_ndjson_clustered`), which helps only one predetermined partition key.
- **Venturi Tier 2 (columnar, unclustered):**
  Consider `SELECT id WHERE status = "error"` over the same `400,000` records in arbitrary original order:
  1. Read only the `status` column chunk (local dictionary code of `1 B`/row, or `<= 100 KB` with RLE/bit-packing for low cardinality): **`~400 KB`** maximum uncompressed.
  2. Evaluate `code == dict["error"]` in SIMD to produce the exact match positions ($2{,}000$ indices out of $400{,}000$).
  3. Perform **late materialization** on `id`: read or index only the `2,000` matching `8 B` values (**`16 KB`** useful payload, or a tiny subset of pages).

$$\text{Bytes read (Venturi)} \approx 416\text{ KB} \quad \text{vs.} \quad 51.20\text{ MB (Tesla .tvj)}$$

That is **`0.81%` of raw volume** — a **$\sim 123\times$ I/O reduction** (and in the implemented v2 engine with 1-bit dictionaries and `SparseU64Reader`, **`0.05 MB` = `0.11%`**) — **with zero clustering, zero false positives, and identical behavior for `status != "ok"` or `< 4 B` tokens**.

---

## 2. Logical Geometry of *Stripes* and Typed *Zone Maps*

The persistent storage unit is the **Stripe** ($\text{Stripe} = S \in [4{,}096, 65{,}536]$ records), grouped into immutable data files once sealed, accompanied by a compact per-stripe **Catalog/Footer**.

```text
+-------------------------------------------------------------------+
| Stripe (S = 16,384 records, ~2 MiB equivalent JSON)               |
|  +-- Column "/id"         [U64 | ZoneMap(min, max, nulls=0)]      |
|  +-- Column "/status"     [DictStr(u8) | Dict={"ok","error","warn"}]
|  +-- Column "/latency_us" [I64 | ZoneMap(min, max, nulls=12)]     |
|  +-- Column "/msg"        [RawStr + optional JsonSig512 (Tesla!)] |
|  +-- Column "_residual"   [Compact raw JSON of remaining fields]  |
|  +-- Stripe Footer        [offsets, lengths, CRC32, metadata]     |
+-------------------------------------------------------------------+
```

### Per-Type Descriptors (Instead of Only `JsonSig512`)

| Physical Type | Data Encoding | Pruning Metadata (*Zone Map*) | Queries Answered Without Reading Data |
|---|---|---|---|
| **`I64` / `U64` / `F64`** | Aligned array (or *frame-of-reference* / delta) + optional *validity bitmap* | `(min, max, null_count, sum_hint)` (`~32 B`) | `COUNT`, `MIN`, `MAX`, `IS NULL`, exact range pruning (`latency > 8900`) |
| **`Bool`** | Packed bitmask ($S/8$ bytes = `2 KiB` per 16k rows) | `(true_count, false_count, null_count)` (`~12 B`) | Direct `COUNT`; immediate skip if `true_count == 0` |
| **`DictStr`** *(low cardinality)* | Local dictionary + `u8`/`u16` codes (or bit-packed $\lceil \log_2 |D| \rceil$ bits) | Stripe unique-value list + presence bitmask | Exact pruning for `=`, `!=`, `IN (...)`, including `< 4 B` strings |
| **`RawStr`** *(high cardinality)* | `u32` offset vector + contiguous UTF-8 arena | Length bounds `(min_len, max_len)` + **`JsonSig512` (Tesla bridge!)** | Length bounds and 4-gram free-text pruning |
| **`_residual`** *(lossless fallback)* | Compact NDJSON of unpromoted fields | `non_empty_count` + optional `JsonSig512` | 100% lossless row reconstruction without dropping rare fields |

**Manifest Scale Comparison:**
For `400,000` rows with $S = 16{,}384$ (`25` stripes) and `8` columns ($\sim 32\text{ B}$ metadata each):
- Analytical Venturi manifest: $25 \times 8 \times 32\text{ B} = \mathbf{6.4\text{ KB}}$ (versus **`37.20 MB`** for Tesla v1 per-doc `manifest.tvm`, or `38.40 MB` in v2).

---

## 3. Lossless *Shredding* for Semi-Structured JSON

Real JSON has no rigid schema: keys appear and disappear, and the same field may be `200` on one row and `"200"` or `null` on the next. To avoid breaking or rejecting valid records, Venturi defines a **Type-Promotion Lattice** paired with the **Residual Column (`_residual`)**:

```text
          Null
         / |  \
     Bool I64/U64 DictStr
         \  |    /    \
           F64       RawStr
             \        /
          Mixed / Residual  (lossless raw JSON)
```

1. **Monotonic Promotion Rule Within Each Stripe:**
   - If all non-null values of `/latency` in a stripe fit in `I64`, the column is stored as `I64`.
   - If a float (`12.5`) appears, the column promotes to `F64` for that stripe.
   - If an unexpected string or object (`"timeout"`) appears, only conflicting records (or the stripe column past a threshold) fall back to `Mixed`/`_residual`, **keeping parsing 100% exact without dropping or corrupting data**.
2. **Path Promotion Criterion (Preventing Column Explosion):**
   - Only paths whose stripe frequency exceeds $\theta_{\text{freq}}$ (e.g. $\ge 5\%\text{–}10\%$ of rows) within a maximum budget $C_{\max}$ (e.g. `64–256` columns) promote to typed sub-columns.
   - Long-tail fields (per-event unique keys, dynamic tags, arbitrary payloads) stay compact inside `_residual`.
3. **Full Document Preservation:**
   - Any original record can be reconstructed by merging promoted columns with its `_residual` slice. The engine never assumes a global fixed schema — every stripe carries its own promoted column subset.

---

## 4. Lifecycle Inversion: Hot Tail + Incremental Sealing + *Lazy Cracking*

Tesla `.tvj` suffers from two operational drawbacks under real workloads: (a) upfront build cost paid before the first query ($Q^* \approx 500$ in warm RAM in the exploratory run), and (b) no support for continuous appends. Venturi solves both with a **two-zone hybrid architecture**:

### 4.1 Append-Only *Hot Tail*
- Incoming JSON records land directly in an append-only raw NDJSON segment (**zero write amplification**, non-blocking reads).
- Queries scan:
  - **Sealed stripes** via Tier 2 (Zone Maps + typed columns); and
  - The **hot tail** via Tier 1 (stateless *Laminar Structural Projector* at Stage-1 speed).
- When the hot tail reaches threshold $S$ (e.g. `16,384` rows / `2–8 MiB`), a background worker atomically seals a new stripe without rewriting earlier stripes.

### 4.2 *Lazy Cracking* (On-Demand Shredding)
What if a user holds a static `10 GB` NDJSON file without knowing how many queries will run ($Q$ unknown)?

- **On Query 1** (e.g. filter `/status`, project `/id`):
  The engine runs **Tier 1** over the raw file; *during that unavoidable pass*, it persists **only the accessed columns** (`/status` and `/id` + row offsets) into per-stripe columnar *sidecars*.
- **On Query 2** with the same filter or projection:
  `/status` and `/id` are already materialized and read columnarly with zone maps — **without paying an upfront build for all 40 JSON columns**.
- **On Query 3** introducing `/latency_us > 8900`:
  Uses row offsets or reads only the new column on demand and registers it in the stripe catalog.

**Impact on $Q^*$:** Because Query 1 piggybacks on a scan that had to run anyway, the marginal cost of materializing the 2 active columns is a fraction of initial parsing — dropping break-even from $Q^* \approx 500$ down to **$Q^* \approx 1\text{–}3$ queries**.

---

## 5. Integrity, Security, and Determinism Invariants

Inheriting engineering lessons validated in `tanukijson::tesla` (`src/tesla/pack.rs` and `src/tesla/parallel.rs`):

1. **Per-Column-Block Verification (`crc32_ieee` Slice-by-8):**
   Each column chunk and stripe footer records a CRC32 checksum (computable in `#![no_std]` via a `const` `8 KiB` slice-by-8 table), validated on demand before trusting offsets or dictionaries (kept opt-in on selective queries so sparse reads preserve `< 1%` I/O).
2. **Zero-Trust Manifest Flags:**
   Flags such as `PURE_ASCII` or maximum lengths are treated as verifiable hints (or validated at seal time with `is_pure_ascii_simd`), and catalog stripe filenames undergo strict *path traversal* rejection (`..`, absolute separators).
3. **Bit-for-Bit Determinism ($1$ vs. $N$ Threads):**
   Parallel shredding operates over bounded memory batches (e.g. `4,096` rows or `32 MiB` per batch), with deterministic `stripe_id` assignment and stable local dictionary ordering so `threads = 1` and `threads = N` emit identical bytes on disk.

---

## Next Step

With both Venturi tiers specified, the final document shows how **Tesla Valve and Venturi combine** into a single decision matrix, states explicitly where Venturi **fails**, and sets out the empirical falsification protocol:

$\to$ [**04 — Hybrid Synthesis and Falsification Protocol**](./04-synthesis-and-falsification.md)
