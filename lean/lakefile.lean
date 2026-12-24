import Lake
open Lake DSL

package TeslaVenturi where
  version := v!"0.1.0"

/-- Machine-checked foundations for the Tesla-Venturi JSON query architecture:
8-plane nibble-cover exactness, disjunctive n-gram pruning, Stage-1 subtree
vaulting, and vertical permutation invariance + type-promotion lattice. -/
@[default_target]
lean_lib TeslaVenturi where
  globs := #[Glob.andSubmodules `TeslaVenturi]
