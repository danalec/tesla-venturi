/-!
# Vertical Permutation Invariance, Horizontal Collapse, and Lossless Type Lattice

Proves the three structural laws behind Venturi Tier 2 (`01-foundations` & `03-storage`):
1. **Vertical Read-Volume Permutation Invariance**: under late materialization,
   bytes read to evaluate a predicate and project surviving rows are invariant to
   any permutation (`List.Perm`) of the input records.
2. **Horizontal Block Collapse**: if every horizontal block contains at least one
   matching row, 0% of blocks are pruned (`hotBlocks = totalBlocks`).
3. **Lossless Type-Promotion Lattice**: column types form a commutative,
   associative, idempotent join-semilattice whose top element `mixedT` (backed by
   `_residual`) absorbs arbitrary schema heterogeneity without data loss.
-/

namespace TeslaVenturi

/-- Total bytes touched by a vertical columnar scan with late materialization:
`w_pred` bytes per row on the predicate column plus `w_proj` bytes per matching
row on the projected column(s). -/
def verticalBytes {Row : Type} (w_pred w_proj : Nat) (pred : Row → Bool)
    (rows : List Row) : Nat :=
  rows.length * w_pred + (rows.filter pred).length * w_proj

private theorem filter_length_perm {Row : Type} (pred : Row → Bool) :
    ∀ {r1 r2 : List Row}, List.Perm r1 r2 → (r1.filter pred).length = (r2.filter pred).length
  | _, _, .nil => rfl
  | _, _, .cons x h => by
    have ih := filter_length_perm pred h
    cases hx : pred x <;> simp [hx, ih]
  | _, _, .swap x y l => by
    cases hx : pred x <;> cases hy : pred y <;>
      simp [hx, hy] <;> omega
  | _, _, .trans h12 h23 =>
    (filter_length_perm pred h12).trans (filter_length_perm pred h23)

/-- **Theorem (Vertical Permutation Invariance).** Permuting rows arbitrarily
(clustered vs uniformly scattered) does not change the read volume of a
vertical columnar scan. -/
theorem vertical_bytes_perm_invariant {Row : Type} (w_pred w_proj : Nat)
    (pred : Row → Bool) {r1 r2 : List Row} (hperm : List.Perm r1 r2) :
    verticalBytes w_pred w_proj pred r1 = verticalBytes w_pred w_proj pred r2 := by
  unfold verticalBytes
  rw [hperm.length_eq, filter_length_perm pred hperm]

/-- A horizontal block is hot iff at least one row in the block satisfies `pred`. -/
def isHotBlock {Row : Type} (pred : Row → Bool) (blk : List Row) : Bool :=
  blk.any pred

def hotBlockCount {Row : Type} (pred : Row → Bool) (blocks : List (List Row)) : Nat :=
  (blocks.filter (isHotBlock pred)).length

/-- **Horizontal Block Collapse.** If every horizontal block contains at least
one matching row (the uniform dispersion regime where `s · k ≫ 1` or Bloom
false positives fill blocks), horizontal pruning skips zero blocks. -/
theorem horizontal_all_hot_of_every_block_hit {Row : Type} (pred : Row → Bool)
    (blocks : List (List Row))
    (hhit : ∀ blk ∈ blocks, ∃ r ∈ blk, pred r = true) :
    hotBlockCount pred blocks = blocks.length := by
  unfold hotBlockCount
  have hall : blocks.filter (isHotBlock pred) = blocks := by
    apply List.filter_eq_self.mpr
    intro blk hblk
    obtain ⟨r, hr, hpr⟩ := hhit blk hblk
    exact List.any_eq_true.mpr ⟨r, hr, hpr⟩
  rw [hall]

/-- Venturi Tier 2 column-type promotion lattice (`03-storage-tier-shredded-stripes.md`). -/
inductive ColType where
  | nullT
  | boolT
  | intT
  | floatT
  | dictStrT
  | rawStrT
  | mixedT
  deriving DecidableEq, Repr

/-- Lattice join `a ⊔ b` for monotonic type promotion within a stripe.
`nullT` is bottom (absence/null); `intT ⊔ floatT = floatT`; `dictStrT ⊔ rawStrT = rawStrT`;
any incompatible pair promotes to `mixedT` (lossless `_residual`). -/
def ColType.join : ColType → ColType → ColType
  | .nullT, b => b
  | a, .nullT => a
  | .mixedT, _ => .mixedT
  | _, .mixedT => .mixedT
  | .boolT, .boolT => .boolT
  | .intT, .intT => .intT
  | .floatT, .floatT => .floatT
  | .intT, .floatT => .floatT
  | .floatT, .intT => .floatT
  | .dictStrT, .dictStrT => .dictStrT
  | .rawStrT, .rawStrT => .rawStrT
  | .dictStrT, .rawStrT => .rawStrT
  | .rawStrT, .dictStrT => .rawStrT
  | _, _ => .mixedT

theorem colType_join_comm (a b : ColType) : a.join b = b.join a := by
  cases a <;> cases b <;> rfl

theorem colType_join_assoc (a b c : ColType) :
    (a.join b).join c = a.join (b.join c) := by
  cases a <;> cases b <;> cases c <;> rfl

theorem colType_join_idem (a : ColType) : a.join a = a := by
  cases a <;> rfl

theorem colType_join_null_left (a : ColType) : ColType.nullT.join a = a := by
  cases a <;> rfl

theorem colType_join_mixed_absorbing (a : ColType) :
    ColType.mixedT.join a = ColType.mixedT := by
  cases a <;> rfl

end TeslaVenturi
