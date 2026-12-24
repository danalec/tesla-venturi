import TeslaVenturi.NibbleCover
import TeslaVenturi.DisjunctivePrune
import TeslaVenturi.SubtreeVault
import TeslaVenturi.PermutationInvariance

/-!
# Machine-Checked Foundations for the Tesla-Venturi JSON Architecture

Core Lean 4 library (no Mathlib dependency) backing the correctness theorems
in *The Tesla-Venturi Duality: Diodic Prefiltering and Laminar Vertical
Projection for High-Throughput JSON Queries*:

* `TeslaVenturi.NibbleCover` — 8-plane nibble-cover exactness (`compile_nibble_cover`)
  and OR-of-ANDs zero-false-negative admission (`JsonMask`).
* `TeslaVenturi.DisjunctivePrune` — All-or-nothing soundness of disjunctive
  512-bit 4-gram pruning (`JsonSig512::contains_any_query` / `build_query512_any`)
  and counterexample showing dropping an unprunable branch is unsound.
* `TeslaVenturi.SubtreeVault` — Stage-1 string-mask immunity and soundness of
  64-byte block skipping via `popcnt(M_open) - popcnt(M_close)`.
* `TeslaVenturi.PermutationInvariance` — Vertical read-volume invariance under
  row permutations, horizontal block collapse, and the lossless type-promotion
  join-semilattice (`_residual` top element).
-/
