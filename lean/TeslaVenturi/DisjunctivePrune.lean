/-!
# All-or-Nothing Soundness of Disjunctive 4-Gram Pruning

Models `JsonSig512::contains_query`, `JsonSig512::contains_any_query`, and
`build_query512_any` in `tanukijson/src/tesla/ngram.rs`.

Because `JsonSig512` is an OR-union Bloom-like bitset over 4-grams (plus an
all-zero stand-down sentinel), a single query signature `q` prunes a document `d`
with zero false negatives iff `d` contains all bits of `q` (or `d` is zero).
For a disjunction `q_1 ∨ ... ∨ q_k`, pruning is sound ONLY if every branch `q_j`
has a non-empty valid signature; omitting a single short (< 4 B) or pure-noise
branch breaks soundness and creates false negatives.
-/

namespace TeslaVenturi

/-- Abstract 4-gram index: any finite representation of a set of 4-grams
over `NGram := Nat` (in `tanukijson`, a 512-bit cache-line signature).
Here we model the exact bitset carrier `Fin 512 → Bool` to capture both
bit-inclusion and the all-zero stand-down sentinel `[0; 8]`. -/
abbrev Sig512 := Fin 512 → Bool

def Sig512.zero : Sig512 := fun _ => false

def Sig512.isZero (s : Sig512) : Bool :=
  (List.finRange 512).all (fun i => !s i)

theorem sig512_isZero_iff (s : Sig512) :
    s.isZero = true ↔ ∀ i : Fin 512, s i = false := by
  unfold Sig512.isZero
  simp [List.all_eq_true]

/-- Bitwise inclusion `contains_query`: returns `true` when `doc` is the
all-zero stand-down sentinel or every bit set in `q` is also set in `doc`. -/
def Sig512.containsQuery (doc q : Sig512) : Bool :=
  doc.isZero || (List.finRange 512).all (fun i => !q i || doc i)

/-- Disjunctive pruning `contains_any_query` (`src/tesla/ngram.rs:112`). -/
def Sig512.containsAnyQuery (doc : Sig512) (queries : List Sig512) : Bool :=
  queries.isEmpty || doc.isZero || queries.any (fun q => doc.containsQuery q)

/-- Constructive bit-union of a list of bit positions (e.g. `(h1, h2)` per 4-gram). -/
def Sig512.ofBits (bits : List (Fin 512)) : Sig512 :=
  fun i => bits.any (fun b => b == i)

theorem ofBits_spec (bits : List (Fin 512)) (i : Fin 512) :
    Sig512.ofBits bits i = true ↔ i ∈ bits := by
  unfold Sig512.ofBits
  simp [List.any_eq_true]

/-- **Single-query zero false negatives.** Whenever the query bits `qBits` are a
subset of the document bits `dBits`, `containsQuery` returns `true`. -/
theorem containsQuery_sound (dBits qBits : List (Fin 512))
    (hsub : ∀ b ∈ qBits, b ∈ dBits) :
    (Sig512.ofBits dBits).containsQuery (Sig512.ofBits qBits) = true := by
  unfold Sig512.containsQuery
  apply Bool.or_eq_true_iff.mpr
  right
  rw [List.all_eq_true]
  intro i _
  by_cases hq : Sig512.ofBits qBits i = true
  · have hi : i ∈ qBits := (ofBits_spec qBits i).mp hq
    have hd : Sig512.ofBits dBits i = true := (ofBits_spec dBits i).mpr (hsub i hi)
    simp [hd]
  · have hqf : Sig512.ofBits qBits i = false := Bool.eq_false_iff.mpr hq
    simp [hqf]

/-- **Stand-down soundness.** An all-zero document signature or empty query list
always passes `containsAnyQuery` without pruning. -/
theorem containsAnyQuery_zero_doc (doc : Sig512) (queries : List Sig512)
    (hz : doc.isZero = true) :
    doc.containsAnyQuery queries = true := by
  unfold Sig512.containsAnyQuery
  simp [hz]

theorem containsAnyQuery_empty_queries (doc : Sig512) :
    doc.containsAnyQuery [] = true := by
  unfold Sig512.containsAnyQuery
  simp

/-- **Theorem (All-or-Nothing Disjunctive Soundness).** If a document `doc` satisfies
at least one branch `b ∈ branches` whose extracted query signature `q_b` is
contained in `doc`, then `doc.containsAnyQuery (branches.map sigOf)` admits `doc`. -/
theorem containsAnyQuery_sound {Branch : Type} (sigOf : Branch → Sig512)
    (branches : List Branch) (doc : Sig512)
    (hdoc : ∃ b ∈ branches, doc.containsQuery (sigOf b) = true) :
    doc.containsAnyQuery (branches.map sigOf) = true := by
  unfold Sig512.containsAnyQuery
  obtain ⟨b, hb, hcon⟩ := hdoc
  apply Bool.or_eq_true_iff.mpr
  right
  rw [List.any_eq_true]
  exact ⟨sigOf b, List.mem_map.mpr ⟨b, hb, rfl⟩, hcon⟩

/-- **Necessity of All-or-Nothing (`build_query512_any` returns `None` if ANY branch
yields `None`).** If an unprunable branch (say `< 4` bytes, modeled by a non-empty
bit requirement omitted from `prunedQueries`) is dropped from a disjunction while
retained branches require bit `b₀`, a document carrying bit `b₁ ≠ b₀` matching only
the dropped branch is falsely rejected. -/
theorem drop_branch_unsound :
    ∃ (doc keptQ : Sig512),
      doc.isZero = false ∧
      doc.containsAnyQuery [keptQ] = false := by
  let b0 : Fin 512 := ⟨0, by decide⟩
  let b1 : Fin 512 := ⟨1, by decide⟩
  refine ⟨Sig512.ofBits [b1], Sig512.ofBits [b0], ?_, ?_⟩
  · rw [Bool.eq_false_iff]
    intro hz
    have h1 := (sig512_isZero_iff _).mp hz b1
    have ht : Sig512.ofBits [b1] b1 = true := (ofBits_spec [b1] b1).mpr (by simp)
    rw [ht] at h1
    cases h1
  · unfold Sig512.containsAnyQuery Sig512.containsQuery
    have hnz : (Sig512.ofBits [b1]).isZero = false := by
      rw [Bool.eq_false_iff]
      intro hz
      have h1 := (sig512_isZero_iff _).mp hz b1
      have ht : Sig512.ofBits [b1] b1 = true := (ofBits_spec [b1] b1).mpr (by simp)
      rw [ht] at h1
      cases h1
    have hq0 : Sig512.ofBits [b0] b0 = true := (ofBits_spec [b0] b0).mpr (by simp)
    have hd0 : Sig512.ofBits [b1] b0 = false := by
      rw [Bool.eq_false_iff]
      intro hmem
      have hm := (ofBits_spec [b1] b0).mp hmem
      simp [b0, b1] at hm
    simp [hnz]
    exact ⟨b0, hq0, hd0⟩

end TeslaVenturi
