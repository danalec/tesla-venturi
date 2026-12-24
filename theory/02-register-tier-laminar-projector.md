# 02 — Register Tier: The Laminar Structural Projector

> **Antithesis of:** `JsonMask`, `NibblePrefilter`, `parallel_ndjson_mask_slice` (Tesla Valve stateless tier).  
> **Architectural target:** `#![no_std]` + `alloc`, zero external dependencies, direct reuse of `tanukijson::json_scan` Stage-1 primitives.

---

## 1. Why the Row-by-Row Closure Model Saturates on Dense Flows

In the Tesla Valve, the stateless pipeline has the form:

$$\text{bytes} \xrightarrow{\text{JsonMask / NibblePrefilter}} \text{surviving lines } (s \cdot R) \xrightarrow{\text{Ondemand / Tape}} \text{closure } f(\text{line})$$

That design shines when $s \le 0.10$, but hits four structural bottlenecks once $s > 0.15$, when *pretty-print* appears, or when the predicate needs typed semantics:

1. **Wasted State Across Records:** every line re-initializes an `Ondemand`/`Tape` parser, compares or hashes the exact same repeated keys (`"id"`, `"status"`, `"latency_us"`), and discards the context immediately afterward.
2. **Inability to Vectorize Arithmetic Predicates:** a closure `Fn(&str, &mut ParserScratch) -> Option<T>` processes one object at a time. It cannot compare `8` or `16` `u64`/`f64` values inside a single AVX2/AVX-512 register.
3. **Raw-Byte Layout Fragility:** to avoid `Tape`/`Ondemand` cost, `JsonMask::count_decided_lines` requires no extra spaces around `:`, no `\uXXXX` escapes, and no collisions inside sub-objects.
4. **Blindness to Single Giant Documents:** newline splitting (`memchr_newline`) does not exist when the entire input is one `50 MB` JSON document containing a huge array or nested tree.

The **Laminar Structural Projector (Venturi Tier 1)** eliminates the `for each row { parse }` loop and replaces it with a **4-stage** batched streaming pipeline.

---

## 2. The 4 Venturi Stages in Registers

```text
Raw JSON (NDJSON or single document)
  |
  v  [Stage 1] SIMD Structural Mask (json_scan: quotes, escapes, {}[]:,)
  |            `- Immune to whitespace, pretty-print, and escaped inner JSON
  v  [Stage 2] Projection Automaton with Bit-Depth Stack
  |            `- Matches target paths only (e.g., /id, /metrics/latency_us)
  +--(subtree outside projected set)--> [Stage 3] Subtree Vaulting (popcnt {})
  |                                               `- Skips blocks in 64 B jumps
  v  [Stage 4] Transposition into SoA ColumnBatch (S = 1024..4096 rows in L1/L2)
               |- Lazy escape gate: unescape only when (escape_mask & span) != 0
               `- Branchless SIMD evaluation -> selection_mask [u64; S/64] / agg
```

### 2.1 Stage 1 — Syntax-Immune Structural Mask
Reuses the SIMD lexical stage (`PCLMULQDQ` / `PMULL` *carry-less prefix XOR* on x86_64/ARM64 or equivalent SWAR/WASM `simd128`):

- For each 64-byte block, produces one `u64` word per structural class:
  - $M_{\text{str}}$: exact mask of every byte *inside* string literals (computed after resolving `\` escape parity);
  - $M_{\text{esc}}$: positions of real `\` escapes (used to gate unescaping);
  - $M_{\text{open}} = (\text{bits of } \text{\{} \mid \text{bits of } \text{[}) \land \neg M_{\text{str}}$;
  - $M_{\text{close}} = (\text{bits of } \text{\}} \mid \text{bits of } \text{]}) \land \neg M_{\text{str}}$;
  - $M_{\text{colon}}$, $M_{\text{comma}}$ outside $M_{\text{str}}$.

**Immediate Consequence (Syntax Immunity):**
- Whitespace, line breaks, and *pretty-print* belong to no structural token outside strings; they vanish automatically from the mask at zero normalization cost.
- `"payload":"{\"status\":\"error\"}"` has $M_{\text{str}} = 1$ across its entire interior: its inner keys have zeroed bits in $M_{\text{open}}$, $M_{\text{close}}$, and $M_{\text{colon}}$, guaranteeing **zero false positives** from string-nested JSON.

### 2.2 Stage 2 — Projection Automaton with Bit-Depth Stack
Before scanning, the small set of query paths (e.g. `/id`, `/status`, `/metrics/latency_us`) is compiled into a **Static Projection Table**:

- Each path is decomposed by depth $d \in \{1, \dots, D_{\max}\}$ and key length/hash (with exact key-byte verification only on equal-length candidates).
- A compact state register tracks each depth level (`active_prefix_mask: u64`, where bit $k$ indicates path prefix $k$ matched at the current depth).
- **Homonymous keys in distinct sub-objects:** because `depth` increments on `M_open` and decrements on `M_close`, `/status` ($d=1$) **never** collides with `/meta/status` ($d=2$), unlike any raw substring filter.
- **Allocation-free field emission:** when the automaton matches a projected key at $d$ and crosses `:`, it captures only `(start_offset, end_offset, structural_kind)` bounded by the next bit in $M_{\text{comma}} \lor M_{\text{close}}$ at the same depth.

### 2.3 Stage 3 — *Subtree Vaulting* (Single-Document Structural Skipping)
When the automaton enters a `{` or `[` key that **is not a prefix of any projected path** (e.g. `"stacktrace": { ... 20 KB of frames ... }` or `"history": [ ... ]`), execution switches into **laminar skip mode**:

- Consumes full 64-byte words directly from $M_{\text{open}}$ and $M_{\text{close}}$ via popcounts (`count_ones()` / `VPOPCNTDQ`) and running depth sum:
  $$\Delta d = \text{popcnt}(M_{\text{open}}) - \text{popcnt}(M_{\text{close}})$$
- Until depth returns to the entry level of the skipped field, **no key is read, no number is parsed, and no string is copied**.
- If depth returns inside a 64-byte word, a short bit loop (`tzcnt` / `blsi` over `M_open | M_close`) pinpoints the exact closing `}` or `]`.

This directly covers the regime explicitly out of scope for the Tesla Valve: **a single giant JSON document** (e.g. a `10–100 MB` API payload where only 3 fields matter).

### 2.4 Stage 4 — SoA `ColumnBatch` Transposition + Lazy Escape Gate
Instead of invoking a per-document closure, the projector writes captured values into a **`ColumnBatch`** of $S_{\text{batch}} \in [1{,}024, 4{,}096]$ records in **Structure of Arrays (SoA)** layout:

```rust
// Conceptual #![no_std] + alloc layout (64 B cache-line aligned)
struct ColumnBatch {
    len: usize,                  // 0..=4096
    validity: Vec<u64>,          // per-column presence bitmask (len / 64 words)
    // Typed columns per projection plan:
    // - U64 / I64 / F64: Vec<u64> / Vec<i64> / Vec<f64>
    // - DictStr:         Vec<u16> + batch-local dictionary
    // - RawSpan:         Vec<(u32, u32)> + slice reference into input buffer
}
```

#### L1/L2 Cache Sizing
For $S_{\text{batch}} = 2{,}048$ rows and 4 active `8 B` columns (plus `256 B` validity bitmask per column):

$$\text{Active footprint} = 4 \times (2{,}048 \times 8\text{ B} + 256\text{ B}) = 66.5\text{ KiB}$$

The entire batch fits comfortably inside private per-core L2 cache (`256 KiB–1 MiB` on modern CPUs such as Ryzen 7000) and maintains strong L1d locality (`32–48 KiB`) during predicate evaluation.

#### Lazy Escape Gate (`M_esc`)
When capturing a string span `[a, b)`:
- If `(M_esc_slice == 0)` (no `\` between `a` and `b`), the raw UTF-8 slice **is already identical** to the decoded JSON value and can be compared or interned zero-copy as `&input[a..b]`.
- Only when `M_esc` has at least one bit set in `[a, b)` is the `\uXXXX` / `\"` / `\\` decoder invoked into a scratch arena. The common case pays **zero unescaping instructions**.

#### Branchless SIMD Evaluation and Aggregation
Over a populated `ColumnBatch`:
- Numeric predicates (`latency_us > 8900`, `code != 200`, `price BETWEEN 10 AND 50`) become pure vector comparisons emitting `selection_mask: [u64; S/64]`.
- Short tokens (`< 4 B`, e.g. `"ok"`, `"id"`, `"EU"`) resolve via direct `u8`/`u16` dictionary-code equality — bypassing the 4-byte minimum of `build_query512`.
- Aggregations (`SUM`, `MIN`, `MAX`, `COUNT`) accumulate directly in vector registers masked by `selection_mask`, without building objects or firing callbacks.

---

## 3. Correctness and Parallelism Contracts (`#![no_std]` + `std`)

1. **Zero False Negatives and Zero False Positives:**
   Unlike a probabilistic prefilter, Tier 1 performs exact RFC 8259 structural projection along observed paths. It requires no downstream `Tape` re-verification for nesting or escapes.
2. **`#![no_std]` + `alloc` Invariant:**
   All 4 stages (`Stage-1` $\to$ automaton $\to$ *vaulting* $\to$ `ColumnBatch`) depend only on `core` + `alloc`. Parallel NDJSON chunking across cores (`std::thread::scope`) lives strictly behind the optional `feature = "std"` adapter.
3. **Deterministic NDJSON Parallelism:**
   Chunk boundaries align on `\n` (via `memchr_newline` outside strings, or using the NDJSON guarantee of one record per line). Each worker processes batches of $S_{\text{batch}}$ rows with zero per-row allocations and zero lock contention; partial reductions (`ColumnBatch` or aggregation accumulators) merge in chunk order.

---

## Next Step

Tier 1 handles in-memory streams and one-shot queries ($Q = 1$) of width $N$. For repeated queries over large on-disk files where Tesla `.tvj` requires $Q^* \approx 500$ or collapses on uniform hits (`1/200`), the next document designs the persistent storage tier:

$\to$ [**03 — Storage Tier: *Shredded Stripes*, *Zone Maps*, and *Lazy Cracking***](./03-storage-tier-shredded-stripes.md)
