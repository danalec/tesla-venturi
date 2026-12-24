/-!
# 8-Plane Nibble-Cover Exactness & OR-of-ANDs Zero False Negatives

Models `tanukijson`'s `ByteClass`, `compile_nibble_cover` (`src/tesla/mask.rs`),
and multi-branch OR-of-ANDs `JsonMask` admission.

Every byte `b : UInt8` splits into a low nibble `b % 16` and high nibble `b / 16`.
When a `ByteClass` has at most 8 distinct non-empty high-nibble row patterns,
assigning one plane bit `p < 8` to each distinct row pattern encodes exact
membership as `(lo[lowNibble b] &&& hi[highNibble b]) ≠ 0`.
-/

namespace TeslaVenturi

/-- A predicate over bytes, corresponding to `tanukijson::tesla::ByteClass`. -/
abbrev BytePred := UInt8 → Bool

/-- Low nibble (bits 0..3) of a byte. -/
def lowNibble (b : UInt8) : Fin 16 :=
  ⟨b.toNat % 16, Nat.mod_lt _ (by decide)⟩

/-- High nibble (bits 4..7) of a byte. -/
def highNibble (b : UInt8) : Fin 16 :=
  ⟨b.toNat / 16, by have := b.toNat_lt; omega⟩

/-- Reconstruct a byte from its high and low nibbles. -/
def fromNibbles (h l : Fin 16) : UInt8 :=
  UInt8.ofNat (h.val * 16 + l.val)

theorem fromNibbles_high_low (b : UInt8) :
    fromNibbles (highNibble b) (lowNibble b) = b := by
  simp only [fromNibbles, highNibble, lowNibble]
  have hb : b.toNat < 256 := b.toNat_lt
  have hdiv : b.toNat / 16 * 16 + b.toNat % 16 = b.toNat := by omega
  rw [hdiv]
  exact UInt8.ofNat_toNat

/-- Bit `p` of byte `x` (`0..7`). -/
def byteBit (x : UInt8) (p : Fin 8) : Bool :=
  x.toNat.testBit p.val

/-- Evaluate a nibble-cover table pair `(lo, hi)` on byte `b`, corresponding
to `(vpshufb lo[low] & vpshufb hi[high]) != 0` in `mask.rs`. -/
def nibbleEval (lo hi : Fin 16 → UInt8) (b : UInt8) : Bool :=
  (lo (lowNibble b) &&& hi (highNibble b)) != 0

/-- An abstract plane assignment witnessing `compile_nibble_cover`:
for each high nibble `h : Fin 16`, if the row for `h` is non-empty, `rowPlane h`
gives its assigned plane index `p : Fin 8` such that rows with distinct bit
patterns receive distinct plane indices, and `lo[l]` sets bit `p` iff row `h`
contains `(h, l)`. -/
structure ValidNibbleCover (c : BytePred) (lo hi : Fin 16 → UInt8) where
  rowNonEmpty : Fin 16 → Bool
  rowPlane : Fin 16 → Fin 8
  nonEmpty_spec : ∀ h, rowNonEmpty h = true ↔ ∃ l : Fin 16, c (fromNibbles h l) = true
  hi_bit_iff : ∀ h (p : Fin 8),
    byteBit (hi h) p = true ↔ (rowNonEmpty h = true ∧ rowPlane h = p)
  lo_bit_iff : ∀ l (p : Fin 8),
    byteBit (lo l) p = true ↔
      ∃ h : Fin 16, rowNonEmpty h = true ∧ rowPlane h = p ∧ c (fromNibbles h l) = true
  plane_inj : ∀ h₁ h₂ l,
    rowNonEmpty h₁ = true → rowNonEmpty h₂ = true →
    rowPlane h₁ = rowPlane h₂ → c (fromNibbles h₁ l) = c (fromNibbles h₂ l)

private theorem exists_bit8 (n : Nat) (hne : n ≠ 0) (hlt : n < 256) :
    ∃ p : Fin 8, n.testBit p.val = true := by
  have step : ∀ k, (n / 2 ^ k) % 2 = 1 → n.testBit k = true := by
    intro k hk
    simp [Nat.testBit, Nat.shiftRight_eq_div_pow, Nat.one_and_eq_mod_two, hk]
  if h0 : (n / 1) % 2 = 1 then exact ⟨⟨0, by decide⟩, step 0 (by simpa using h0)⟩
  else if h1 : (n / 2) % 2 = 1 then exact ⟨⟨1, by decide⟩, step 1 (by simpa using h1)⟩
  else if h2 : (n / 4) % 2 = 1 then exact ⟨⟨2, by decide⟩, step 2 (by simpa using h2)⟩
  else if h3 : (n / 8) % 2 = 1 then exact ⟨⟨3, by decide⟩, step 3 (by simpa using h3)⟩
  else if h4 : (n / 16) % 2 = 1 then exact ⟨⟨4, by decide⟩, step 4 (by simpa using h4)⟩
  else if h5 : (n / 32) % 2 = 1 then exact ⟨⟨5, by decide⟩, step 5 (by simpa using h5)⟩
  else if h6 : (n / 64) % 2 = 1 then exact ⟨⟨6, by decide⟩, step 6 (by simpa using h6)⟩
  else if h7 : (n / 128) % 2 = 1 then exact ⟨⟨7, by decide⟩, step 7 (by simpa using h7)⟩
  else
    exfalso
    omega

private theorem byteBit_and (x y : UInt8) (p : Fin 8) :
    byteBit (x &&& y) p = (byteBit x p && byteBit y p) := by
  unfold byteBit
  have htest : (x &&& y).toNat = x.toNat &&& y.toNat := UInt8.toNat_and x y
  rw [htest, Nat.testBit_and]

private theorem exists_bit_and_iff (x y : UInt8) :
    (x &&& y) ≠ 0 ↔ ∃ p : Fin 8, byteBit x p = true ∧ byteBit y p = true := by
  constructor
  · intro hne
    have hpos : (x &&& y).toNat ≠ 0 := fun h0 => hne (UInt8.toNat.inj (by simpa using h0))
    obtain ⟨p, hp⟩ := exists_bit8 (x &&& y).toNat hpos (x &&& y).toNat_lt
    have hbb : byteBit (x &&& y) p = true := hp
    rw [byteBit_and, Bool.and_eq_true] at hbb
    exact ⟨p, hbb⟩
  · rintro ⟨p, hx, hy⟩ hzero
    have hbb : byteBit (x &&& y) p = true := by
      rw [byteBit_and, hx, hy]
      rfl
    rw [hzero] at hbb
    unfold byteBit at hbb
    simp at hbb

/-- **Theorem (8-Plane Nibble-Cover Exactness).** Any valid 8-plane row-pattern
cover decides `ByteClass` membership with zero false positives and zero false negatives. -/
theorem nibbleCover_iff {c : BytePred} {lo hi : Fin 16 → UInt8}
    (hcov : ValidNibbleCover c lo hi) (b : UInt8) :
    nibbleEval lo hi b = true ↔ c b = true := by
  unfold nibbleEval
  rw [bne_iff_ne, exists_bit_and_iff]
  constructor
  · rintro ⟨p, hlo, hhi⟩
    have ⟨hne_b, hp_b⟩ := (hcov.hi_bit_iff (highNibble b) p).mp hhi
    obtain ⟨h', hne_h', hp_h', hc⟩ := (hcov.lo_bit_iff (lowNibble b) p).mp hlo
    have hpeq : hcov.rowPlane h' = hcov.rowPlane (highNibble b) := hp_h'.trans hp_b.symm
    have hceq := hcov.plane_inj h' (highNibble b) (lowNibble b) hne_h' hne_b hpeq
    rw [← fromNibbles_high_low b, ← hceq]
    exact hc
  · intro hcb
    have hcb' : c (fromNibbles (highNibble b) (lowNibble b)) = true := by
      simpa [fromNibbles_high_low b] using hcb
    have hne : hcov.rowNonEmpty (highNibble b) = true :=
      (hcov.nonEmpty_spec (highNibble b)).mpr ⟨lowNibble b, hcb'⟩
    let p := hcov.rowPlane (highNibble b)
    refine ⟨p, ?_, ?_⟩
    · exact (hcov.lo_bit_iff (lowNibble b) p).mpr ⟨highNibble b, hne, rfl, hcb'⟩
    · exact (hcov.hi_bit_iff (highNibble b) p).mpr ⟨hne, rfl⟩

/-- A compiled branch: conjunction of positioned byte predicates `(shift, pred)`
over a record buffer `buf`. -/
abbrev Branch := List (Nat × BytePred)

def Branch.matchesAt (br : Branch) (buf : List UInt8) (i : Nat) : Bool :=
  br.all (fun (s, p) => match buf[i + s]? with | some b => p b | none => false)

/-- Multi-branch OR-of-ANDs `JsonMask` admission. -/
def maskMatchesAt (branches : List Branch) (buf : List UInt8) (i : Nat) : Bool :=
  branches.any (fun br => br.matchesAt buf i)

/-- **Zero false negatives for OR-of-ANDs mask disjunction.** If a document admits
any branch in `branches` at offset `i`, `maskMatchesAt` admits `i`. -/
theorem mask_disjunction_sound (branches : List Branch) (buf : List UInt8) (i : Nat)
    (br : Branch) (hmem : br ∈ branches) (hmatch : br.matchesAt buf i = true) :
    maskMatchesAt branches buf i = true := by
  unfold maskMatchesAt
  exact List.any_eq_true.mpr ⟨br, hmem, hmatch⟩

/-- Relaxing any branch's byte predicates (over-approximation) preserves admission. -/
theorem branch_relaxation_sound (br1 br2 : Branch) (buf : List UInt8) (i : Nat)
    (hrel : ∀ s p2, (s, p2) ∈ br2 → ∃ p1, (s, p1) ∈ br1 ∧ ∀ b, p1 b = true → p2 b = true)
    (h1 : br1.matchesAt buf i = true) :
    br2.matchesAt buf i = true := by
  unfold Branch.matchesAt at *
  rw [List.all_eq_true] at *
  intro ⟨s, p2⟩ hmem2
  obtain ⟨p1, hmem1, himp⟩ := hrel s p2 hmem2
  have h1' := h1 (s, p1) hmem1
  cases hget : buf[i + s]? with
  | none => simp [hget] at h1'
  | some b =>
    simp only [hget] at h1' ⊢
    exact himp b h1'

end TeslaVenturi
