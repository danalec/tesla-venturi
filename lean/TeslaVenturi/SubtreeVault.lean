/-!
# Stage-1 String-Mask Immunity & Subtree Vaulting Soundness

Models Stage-1 structural masks (`M_open`, `M_close`, `M_str`) and Venturi Tier 1
Subtree Vaulting (Stage 3): skipping whole 64-byte structural blocks using only
`Δd = popcnt(M_open) - popcnt(M_close)` without inspecting intermediate keys.
-/

namespace TeslaVenturi

/-- Structural token classification outside string literals (`M_str = 0`).
All bytes inside string literals (including escaped `{`, `}`, `[`, `]`, `"`)
map to `other` once `M_str` is masked out. -/
inductive StructTok where
  | openB
  | closeB
  | other
  deriving DecidableEq, Repr

def StructTok.delta : StructTok → Int
  | .openB => 1
  | .closeB => -1
  | .other => 0

def countOpen (blk : List StructTok) : Nat :=
  blk.count .openB

def countClose (blk : List StructTok) : Nat :=
  blk.count .closeB

/-- Net depth change across a 64-byte structural mask block:
`popcnt(M_open) - popcnt(M_close)`. -/
def blockDelta (blk : List StructTok) : Int :=
  (countOpen blk : Int) - (countClose blk : Int)

/-- Depth trace after scanning a token stream from initial depth `d`. -/
def finalDepth (d : Int) (blk : List StructTok) : Int :=
  d + (blk.map StructTok.delta).sum

private theorem sum_delta_eq_blockDelta (blk : List StructTok) :
    (blk.map StructTok.delta).sum = blockDelta blk := by
  induction blk with
  | nil =>
    simp [blockDelta, countOpen, countClose]
  | cons t ts ih =>
    cases t <;> simp [blockDelta, countOpen, countClose, StructTok.delta] at ih ⊢ <;> omega

/-- **Block depth invariant.** Scanning a block token-by-token changes depth by
exactly `popcnt(M_open) - popcnt(M_close)`. -/
theorem depth_after_block (d : Int) (blk : List StructTok) :
    finalDepth d blk = d + blockDelta blk := by
  unfold finalDepth
  rw [sum_delta_eq_blockDelta]

/-- **Block additivity.** Block deltas compose additively across consecutive
64-byte blocks. -/
theorem blockDelta_append (b1 b2 : List StructTok) :
    blockDelta (b1 ++ b2) = blockDelta b1 + blockDelta b2 := by
  rw [← sum_delta_eq_blockDelta, ← sum_delta_eq_blockDelta, ← sum_delta_eq_blockDelta]
  simp [List.map_append, List.sum_append]

/-- Every prefix of `blk` has at most as many close delimiters as `blk`. -/
private theorem countClose_take_le (blk : List StructTok) (k : Nat) :
    countClose (blk.take k) ≤ countClose blk := by
  induction blk generalizing k with
  | nil => simp [countClose]
  | cons t ts ih =>
    cases k with
    | zero => simp [countClose]
    | succ k' =>
      cases t <;> simp [countClose] at ih ⊢ <;>
        have := ih k' <;> omega

/-- At any prefix, depth cannot drop below `d - countClose blk`. -/
private theorem prefix_depth_lower_bound (d : Int) (blk : List StructTok) (k : Nat) :
    d - (countClose blk : Int) ≤ finalDepth d (blk.take k) := by
  rw [depth_after_block]
  have hc := countClose_take_le blk k
  unfold blockDelta
  omega

/-- **Theorem (Subtree Vaulting Soundness).** When skipping an irrelevant subtree
entered from parent depth `d0` (so current depth `d > d0`), if a 64-byte block
satisfies `d - popcnt(M_close) > d0`, then *no* prefix of the block ever reaches
depth `≤ d0`. Consequently, jumping over the entire 64-byte block using only
`d' = d + blockDelta blk` cannot overshoot the subtree's closing delimiter. -/
theorem vault_safe_skip (d d0 : Int) (blk : List StructTok)
    (hsafe : d - (countClose blk : Int) > d0) (k : Nat) :
    finalDepth d (blk.take k) > d0 := by
  have hlb := prefix_depth_lower_bound d blk k
  omega

/-- **Stage-1 String-Mask Immunity.** A raw byte classified with `inString : Bool`
contributes to `M_open`/`M_close` only when `inString = false`. Replacing any
string-interior span (even one containing `"{\"status\":\"error\"}"`) leaves the
masked structural token sequence and depth trace identically unchanged. -/
def maskByString (raw : List (StructTok × Bool)) : List StructTok :=
  raw.map (fun (t, inStr) => if inStr then .other else t)

theorem masked_string_preserves_depth (d : Int)
    (pre strSpan post : List StructTok) :
    finalDepth d (maskByString
      (pre.map (·, false) ++ strSpan.map (·, true) ++ post.map (·, false))) =
    finalDepth d (pre ++ post) := by
  have h1 : (pre.map (·, false)).map (fun (t, inStr) => if inStr then StructTok.other else t) = pre := by
    induction pre <;> simp [*]
  have h2 : (post.map (·, false)).map (fun (t, inStr) => if inStr then StructTok.other else t) = post := by
    induction post <;> simp [*]
  have hstr : (List.map StructTok.delta
      (List.map (fun (x : StructTok × Bool) => if x.2 then StructTok.other else x.1)
        (strSpan.map (·, true)))).sum = 0 := by
    induction strSpan with
    | nil => simp
    | cons _ _ ih => simp [StructTok.delta] at ih ⊢; exact ih
  unfold maskByString finalDepth
  simp only [List.map_append, h1, h2, List.sum_append]
  rw [hstr]
  omega

end TeslaVenturi
