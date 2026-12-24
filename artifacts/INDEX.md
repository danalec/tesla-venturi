# Reproducible-Artifact Index

Every quantitative claim about `tanukijson` in `tesla-venturi.tex` comes verbatim from either our native **Host A (Windows 11)** and **Host B (CachyOS)** measurement transcripts archived here, the archived `v0.3.1` (`494d19b`) head-to-head `simdjson` comparison in `tanukijson/docs/benchmarks.md`, or — strictly separated in Appendix C (`app:v090`) — the single-host CachyOS Zen 4 `v0.9.0` measurements in [`tanukijson/docs/benchmarks.md` (`v0.9.0`)](https://github.com/danalec/tanukijson/blob/v0.9.0/docs/benchmarks.md) (release [`v0.9.0`](https://github.com/danalec/tanukijson/releases/tag/v0.9.0)).

> **Note on raw transcript commit hashes:** The raw `.txt` files below preserve verbatim terminal output captured at local dev commit `99c2d17` (and `de31618` for the `simdjson` baseline, matching snapshot `v0.3.1` / `494d19b`).

Zero measurements in this paper were collected inside WSL2 or any hypervisor translation layer.

## Host A Transcripts (Native Windows 11, 2026-12-12)

- **Host A Hardware / OS:** Microsoft Windows 11 Pro N (`10.0.26300`, build `26300`), AMD Ryzen 9 7950X3D (`16` cores / `32` logical CPUs, AVX-512), `rustc 1.100.1 (20ddd0171 2026-11-25)`, `RUSTFLAGS="-C target-cpu=native"`, `tanukijson v0.3.1` (`494d19b`; local dev `99c2d17`).

| File | Command | Captures |
|---|---|---|
| `artifacts/bench-windows-7950x3d.txt` | `.\scripts\bench-windows.ps1` | `throughput_probe` (1T/MT Stage 1), `json_bench`, `tesla_bench` (`400,000` docs, `51.21 MB`), `venturi_bench` (`E1–E6`, `400,000` docs, `46.40 MB`) |
| `artifacts/tesla-ablation-windows-7950x3d.txt` | `TANUKIJSON_ABLATE_{NGRAM,MASK,CLUSTER}=1 tesla_bench.exe` | Isolated Tesla Valve runtime ablations with hit-count parity assertions |
| `artifacts/venturi-ablation-windows-7950x3d.txt` | `VENTURI_ABLATE_{SOA,VAULT,ZONEMAP,ESC_GATE}=1 venturi_bench.exe` | Isolated Venturi runtime ablations across E1–E6 with strict parity assertions |

## Host B Transcripts (Native CachyOS Linux, 2026-12-12)

- **Host B Hardware / OS:** CachyOS (`Linux 7.3.8-1-cachyos x86_64`), AMD Ryzen 7 255 w/ Radeon 780M Graphics (`5` cores / `10` logical CPUs, AVX-512, `tmpfs` `/tmp`), `rustc 1.100.1 (20ddd0171 2026-11-25)`, `RUSTFLAGS="-C target-cpu=native"`, `tanukijson v0.3.1` (`494d19b`; local dev `99c2d17`).

| File | Command | Captures |
|---|---|---|
| `artifacts/bench-cachyos-ryzen7-255.txt` | `cargo test --release -- throughput_probe --ignored --nocapture` + `json_bench` + `tesla_bench` + `venturi_bench` | Cross-host Stage-1 probe, core JSON, Tesla Valve, and Venturi E1–E6 suite |
| `artifacts/tesla-ablation-cachyos-ryzen7-255.txt` | `TANUKIJSON_ABLATE_{NGRAM,MASK,CLUSTER}=1 ./target/release/examples/tesla_bench` | Cross-host Tesla Valve runtime ablations |
| `artifacts/venturi-ablation-cachyos-ryzen7-255.txt` | `VENTURI_ABLATE_{SOA,VAULT,ZONEMAP,ESC_GATE}=1 ./target/release/examples/venturi_bench` | Cross-host Venturi runtime ablations across E1–E6 |

## Head-to-Head vs `simdjson` Reference

- **Source:** [`tanukijson/docs/benchmarks.md`](https://github.com/danalec/tanukijson/blob/main/docs/benchmarks.md) (`v0.3.1` snapshot `494d19b`; local dev `de31618`), comparing `tanukijson` (`RUSTFLAGS="-C target-cpu=native"`) against upstream `simdjson` (`commit 0fd234a`, `SIMDJSON_IMPL=icelake`) on both **Windows 11 (Ryzen 9 7950X3D)** and **CachyOS (Ryzen 7 255)** across the 14-corpus VLDB 2019 suite, `twitter.json`, `citm_catalog.json`, `canada.json`, `amazon_cellphones_100x`, and `ndjson_400k`. For the subsequent `v0.9.0` CachyOS Zen 4 A/B and `simdjson` numbers summarized in Appendix C (`app:v090`), see [`tanukijson/docs/benchmarks.md` at `v0.9.0`](https://github.com/danalec/tanukijson/blob/v0.9.0/docs/benchmarks.md).

## Lean 4 Proofs (Machine-Checked)

All formal theorems in Section 4 (`sec:math`) and Appendix B (`app:lean`) live under `lean/` (`lean/lean-toolchain` pinned at `leanprover/lean4:v4.35.0`, core Lean only, no Mathlib dependency, zero `sorry`):

| Module | Proved Claims |
|---|---|
| `lean/TeslaVenturi/NibbleCover.lean` | `nibbleCover_iff` (8-plane nibble-cover exactness), `mask_disjunction_sound`, `branch_relaxation_sound` |
| `lean/TeslaVenturi/DisjunctivePrune.lean` | `containsQuery_sound`, `containsAnyQuery_zero_doc`, `containsAnyQuery_empty_queries`, `containsAnyQuery_sound`, `drop_branch_unsound` |
| `lean/TeslaVenturi/SubtreeVault.lean` | `depth_after_block`, `blockDelta_append`, `vault_safe_skip`, `masked_string_preserves_depth` |
| `lean/TeslaVenturi/PermutationInvariance.lean` | `vertical_bytes_perm_invariant`, `horizontal_all_hot_of_every_block_hit`, `colType_join_comm`, `colType_join_assoc`, `colType_join_idem`, `colType_join_null_left`, `colType_join_mixed_absorbing` |
