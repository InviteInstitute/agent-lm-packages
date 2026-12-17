/-!
# The four momentary triggers with Day G (learner_models/triggers.py)

`detect` copies the loop of `detect_run_triggers`, armed flags and all. `spec` says
when each trigger fires with no state at all, only counts read off the runs before
it. `detect_eq_spec` proves the two give the same list, and the theorems after it
read the rules off `spec`.

An edit distance is `Option Nat`: `none` is a run that has nothing to compare to
(the first run, the first after a playground switch, a program over
MAX_DIFF_BLOCKS).
-/
namespace LearnerProofs.Triggers

def resilienceZeros : Nat := 4
def wheelZeros : Nat := 3
def explorerDistance : Nat := 13

inductive Kind where
  | resilience
  | wheelSpinDayG
  | explorer
  | iterative
  deriving DecidableEq, Repr

/-! ## The model -/

structure St where
  zeros : Nat
  wheelArmed : Bool
  iters : Nat
  iterArmed : Bool
  deriving DecidableEq, Repr

def St.init : St := ⟨0, true, 0, true⟩

/-- The loop body for one run with a distance, split on `ed == 0`. The fires come
out in the order the Python appends them. -/
def step (thr : Nat) (s : St) (ed : Nat) : St × List Kind :=
  if ed = 0 then
    let z := s.zeros + 1
    let fire := decide (wheelZeros ≤ z) && s.wheelArmed
    (⟨z, s.wheelArmed && !fire, 0, true⟩, if fire then [.wheelSpinDayG] else [])
  else
    let c := s.iters + 1
    let fire := decide (thr ≤ c) && s.iterArmed
    (⟨0, true, c, s.iterArmed && !fire⟩,
     (if resilienceZeros ≤ s.zeros then [.resilience] else []) ++
     (if explorerDistance ≤ ed then [.explorer] else []) ++
     (if fire then [.iterative] else []))

def go (thr : Nat) : St → Nat → List (Option Nat) → List (Kind × Nat)
  | _, _, [] => []
  | s, i, none :: rest => go thr s (i + 1) rest
  | s, i, some ed :: rest =>
    (step thr s ed).2.map (·, i) ++ go thr (step thr s ed).1 (i + 1) rest

/-- detect_run_triggers, without the detail dicts. -/
def detect (thr : Nat) (eds : List (Option Nat)) : List (Kind × Nat) :=
  go thr St.init 0 eds

/-! ## The rules, with no state -/

def zeroStep (z : Nat) : Option Nat → Nat
  | none => z
  | some ed => if ed = 0 then z + 1 else 0

def editStep (c : Nat) : Option Nat → Nat
  | none => c
  | some ed => if ed = 0 then 0 else c + 1

/-- Zero-edit runs since the last real edit. A `none` run neither counts nor breaks it. -/
def zeroStreak (l : List (Option Nat)) : Nat := l.foldl zeroStep 0

/-- Real edits since the last zero-edit run. A `none` run neither counts nor breaks it. -/
def editRun (l : List (Option Nat)) : Nat := l.foldl editStep 0

/-- What fires on a run with distance `ed`, when `z` zero-edit runs and `c` real
edits came right before it. -/
def firesFrom (thr z c ed : Nat) : List Kind :=
  (if 0 < ed ∧ resilienceZeros ≤ z then [.resilience] else []) ++
  (if ed = 0 ∧ z + 1 = wheelZeros then [.wheelSpinDayG] else []) ++
  (if explorerDistance ≤ ed then [.explorer] else []) ++
  (if 0 < ed ∧ c + 1 = max thr 1 then [.iterative] else [])

/-- What fires on a run with distance `ed`, given the runs `pre` before it. -/
def firesAt (thr : Nat) (pre : List (Option Nat)) (ed : Nat) : List Kind :=
  firesFrom thr (zeroStreak pre) (editRun pre) ed

def specGo (thr : Nat) (pre : List (Option Nat)) : List (Option Nat) → List (Kind × Nat)
  | [] => []
  | none :: rest => specGo thr (pre ++ [none]) rest
  | some ed :: rest => (firesAt thr pre ed).map (·, pre.length) ++ specGo thr (pre ++ [some ed]) rest

def spec (thr : Nat) (eds : List (Option Nat)) : List (Kind × Nat) := specGo thr [] eds

/-! ## The model meets the rules -/

/-- The state `detect` holds after the runs `pre`. -/
def stOf (thr : Nat) (pre : List (Option Nat)) : St :=
  ⟨zeroStreak pre, decide (zeroStreak pre < wheelZeros),
   editRun pre, decide (editRun pre < max thr 1)⟩

theorem step_core (thr z c ed : Nat) :
    step thr ⟨z, decide (z < wheelZeros), c, decide (c < max thr 1)⟩ ed =
      (⟨zeroStep z (some ed), decide (zeroStep z (some ed) < wheelZeros),
        editStep c (some ed), decide (editStep c (some ed) < max thr 1)⟩,
       firesFrom thr z c ed) := by
  have hm : 0 < max thr 1 := Nat.lt_of_lt_of_le Nat.zero_lt_one (Nat.le_max_right thr 1)
  have hl := Nat.le_max_left thr 1
  have hr := Nat.le_max_right thr 1
  simp only [step, firesFrom, zeroStep, editStep, wheelZeros, resilienceZeros, explorerDistance]
  by_cases h : ed = 0
  · subst h
    rcases Nat.lt_trichotomy z 2 with hz | rfl | hz
    · simp [hm, show ¬ 2 ≤ z by omega, show z < 3 by omega, show z + 1 < 3 by omega,
        show ¬ z = 2 by omega]
    · simp [hm]
    · simp [hm, show 2 ≤ z by omega, show ¬ z < 3 by omega, show ¬ z + 1 < 3 by omega,
        show ¬ z = 2 by omega]
  · have hp : 0 < ed := Nat.pos_of_ne_zero h
    by_cases h4 : 4 ≤ z <;> by_cases hc : c + 1 = max thr 1 <;> by_cases hc' : c < max thr 1
    all_goals first
      | omega
      | (by_cases ht : thr ≤ c + 1 <;> by_cases hn : c + 1 < max thr 1 <;>
          first | omega | (simp [h, hp, h4, hc, hc', ht, hn] <;> omega))

theorem zeroStreak_snoc (pre : List (Option Nat)) (o : Option Nat) :
    zeroStreak (pre ++ [o]) = zeroStep (zeroStreak pre) o := by
  simp [zeroStreak]

theorem editRun_snoc (pre : List (Option Nat)) (o : Option Nat) :
    editRun (pre ++ [o]) = editStep (editRun pre) o := by
  simp [editRun]

theorem step_stOf (thr : Nat) (pre : List (Option Nat)) (ed : Nat) :
    step thr (stOf thr pre) ed = (stOf thr (pre ++ [some ed]), firesAt thr pre ed) := by
  simp only [stOf, firesAt, zeroStreak_snoc, editRun_snoc]
  exact step_core thr _ _ ed

theorem stOf_none (thr : Nat) (pre : List (Option Nat)) :
    stOf thr (pre ++ [none]) = stOf thr pre := by
  simp only [stOf, zeroStreak_snoc, editRun_snoc, zeroStep, editStep]

theorem go_stOf (thr : Nat) :
    ∀ (rest pre : List (Option Nat)),
      go thr (stOf thr pre) pre.length rest = specGo thr pre rest
  | [], _ => by simp [go, specGo]
  | none :: rest, pre => by
    have ih := go_stOf thr rest (pre ++ [none])
    rw [stOf_none, List.length_append, List.length_singleton] at ih
    simp only [go, specGo, ih]
  | some ed :: rest, pre => by
    have ih := go_stOf thr rest (pre ++ [some ed])
    rw [List.length_append, List.length_singleton] at ih
    simp only [go, specGo, step_stOf, ih]

/-- **The model is the rules.** -/
theorem detect_eq_spec (thr : Nat) (eds : List (Option Nat)) : detect thr eds = spec thr eds := by
  have h := go_stOf thr eds []
  have h0 : stOf thr [] = St.init := by
    simp [stOf, St.init, zeroStreak, editRun, wheelZeros,
      Nat.lt_of_lt_of_le Nat.zero_lt_one (Nat.le_max_right thr 1)]
  rw [h0] at h
  exact h

/-! ## Reading the rules off `spec` -/

theorem mem_specGo (thr : Nat) (k : Kind) (i : Nat) :
    ∀ (rest pre : List (Option Nat)),
      (k, i) ∈ specGo thr pre rest ↔
        pre.length ≤ i ∧ ∃ ed, (pre ++ rest)[i]? = some (some ed) ∧
          k ∈ firesAt thr ((pre ++ rest).take i) ed
  | [], pre => by
    simp only [specGo, List.not_mem_nil, false_iff, List.append_nil]
    rintro ⟨hle, ed, h, -⟩
    simp [List.getElem?_eq_none hle] at h
  | none :: rest, pre => by
    rw [specGo, mem_specGo thr k i rest (pre ++ [none])]
    simp only [List.append_assoc, List.singleton_append, List.length_append, List.length_singleton]
    constructor
    · rintro ⟨hle, ed, h1, h2⟩; exact ⟨by omega, ed, h1, h2⟩
    · rintro ⟨hle, ed, h1, h2⟩
      refine ⟨?_, ed, h1, h2⟩
      rcases Nat.lt_or_ge pre.length i with hlt | hge
      · omega
      · have : i = pre.length := by omega
        subst this; simp at h1
  | some e :: rest, pre => by
    rw [specGo, List.mem_append, mem_specGo thr k i rest (pre ++ [some e])]
    simp only [List.append_assoc, List.singleton_append, List.length_append,
      List.length_singleton, List.mem_map, Prod.mk.injEq]
    constructor
    · rintro (⟨k', hk, rfl, rfl⟩ | ⟨hle, ed, h1, h2⟩)
      · refine ⟨Nat.le_refl _, e, by simp, ?_⟩
        rw [List.take_left' rfl]; exact hk
      · exact ⟨by omega, ed, h1, h2⟩
    · rintro ⟨hle, ed, h1, h2⟩
      rcases Nat.lt_or_ge pre.length i with hlt | hge
      · exact Or.inr ⟨hlt, ed, h1, h2⟩
      · have : i = pre.length := by omega
        subst this
        simp at h1; subst h1
        rw [List.take_left' rfl] at h2
        exact Or.inl ⟨k, h2, rfl, rfl⟩

/-- A trigger fires on run `i` exactly when `firesAt` says so for the runs before it. -/
theorem mem_detect (thr : Nat) (eds : List (Option Nat)) (k : Kind) (i : Nat) :
    (k, i) ∈ detect thr eds ↔ ∃ ed, eds[i]? = some (some ed) ∧ k ∈ firesAt thr (eds.take i) ed := by
  rw [detect_eq_spec, spec, mem_specGo]
  simp

/-- A run with no distance (`none`) never fires anything. -/
theorem fires_only_on_compared_runs {thr eds k i} (h : (k, i) ∈ detect thr eds) :
    ∃ ed, eds[i]? = some (some ed) := by
  obtain ⟨ed, h1, -⟩ := (mem_detect thr eds k i).1 h
  exact ⟨ed, h1⟩

theorem explorer_iff (thr : Nat) (eds : List (Option Nat)) (i : Nat) :
    (.explorer, i) ∈ detect thr eds ↔ ∃ ed, eds[i]? = some (some ed) ∧ explorerDistance ≤ ed := by
  rw [mem_detect]
  simp [firesAt, firesFrom]

theorem wheel_spin_dayg_iff (thr : Nat) (eds : List (Option Nat)) (i : Nat) :
    (.wheelSpinDayG, i) ∈ detect thr eds ↔
      eds[i]? = some (some 0) ∧ zeroStreak (eds.take i) + 1 = wheelZeros := by
  rw [mem_detect]
  constructor
  · rintro ⟨ed, h1, h2⟩
    simp [firesAt, firesFrom] at h2
    obtain ⟨rfl, h⟩ := h2
    exact ⟨h1, h⟩
  · rintro ⟨h1, h2⟩
    exact ⟨0, h1, by simp [firesAt, firesFrom, h2]⟩

theorem resilience_iff (thr : Nat) (eds : List (Option Nat)) (i : Nat) :
    (.resilience, i) ∈ detect thr eds ↔
      ∃ ed, eds[i]? = some (some ed) ∧ 0 < ed ∧ resilienceZeros ≤ zeroStreak (eds.take i) := by
  rw [mem_detect]
  simp [firesAt, firesFrom]

theorem iterative_iff (thr : Nat) (eds : List (Option Nat)) (i : Nat) :
    (.iterative, i) ∈ detect thr eds ↔
      ∃ ed, eds[i]? = some (some ed) ∧ 0 < ed ∧ editRun (eds.take i) + 1 = max thr 1 := by
  rw [mem_detect]
  simp [firesAt, firesFrom]

/-! ## Each streak fires once -/

theorem zeroStreak_append_le (l m : List (Option Nat))
    (hm : ∀ x ∈ m, x = none ∨ x = some 0) : zeroStreak l ≤ zeroStreak (l ++ m) := by
  induction m generalizing l with
  | nil => simp
  | cons x m ih =>
    have hx := hm x (List.mem_cons_self ..)
    have := ih (l ++ [x]) (fun y hy => hm y (List.mem_cons_of_mem _ hy))
    rw [List.append_assoc, List.singleton_append] at this
    refine Nat.le_trans ?_ this
    rcases hx with rfl | rfl <;> simp [zeroStreak, zeroStep]

theorem editRun_append_le (l m : List (Option Nat))
    (hm : ∀ x ∈ m, x = none ∨ ∃ n, x = some (n + 1)) : editRun l ≤ editRun (l ++ m) := by
  induction m generalizing l with
  | nil => simp
  | cons x m ih =>
    have hx := hm x (List.mem_cons_self ..)
    have := ih (l ++ [x]) (fun y hy => hm y (List.mem_cons_of_mem _ hy))
    rw [List.append_assoc, List.singleton_append] at this
    refine Nat.le_trans ?_ this
    rcases hx with rfl | ⟨n, rfl⟩ <;> simp [editRun, editStep]

/-- The runs strictly between `i` and `j`. -/
theorem take_split (eds : List (Option Nat)) {i j : Nat} (hij : i < j) :
    eds.take j = eds.take (i + 1) ++ (eds.take j).drop (i + 1) := by
  conv => lhs; rw [← List.take_append_drop (i + 1) (eds.take j)]
  rw [List.take_take, Nat.min_eq_left (by omega)]

theorem mem_between {eds : List (Option Nat)} {i j : Nat} {x : Option Nat}
    (hx : x ∈ (eds.take j).drop (i + 1)) : ∃ k, i < k ∧ k < j ∧ eds[k]? = some x := by
  obtain ⟨n, hn, hget⟩ := List.getElem_of_mem hx
  have hlen : n + (i + 1) < j := by
    simp only [List.length_drop, List.length_take] at hn; omega
  refine ⟨n + (i + 1), by omega, hlen, ?_⟩
  rw [← hget]
  simp [Nat.add_comm]

theorem zeroStreak_take_succ {eds : List (Option Nat)} {i : Nat} (h : eds[i]? = some (some 0)) :
    zeroStreak (eds.take (i + 1)) = zeroStreak (eds.take i) + 1 := by
  rw [List.take_add_one, h]
  simp [zeroStreak, zeroStep]

theorem editRun_take_succ {eds : List (Option Nat)} {i ed : Nat} (h : eds[i]? = some (some ed))
    (hp : 0 < ed) : editRun (eds.take (i + 1)) = editRun (eds.take i) + 1 := by
  rw [List.take_add_one, h]
  simp [editRun, editStep, Nat.pos_iff_ne_zero.1 hp]

/-- **wheel_spin-dayg fires once per streak of reruns**: between two fires there is a run
with a real edit. -/
theorem wheel_spin_dayg_once (thr : Nat) (eds : List (Option Nat)) {i j : Nat} (hij : i < j)
    (hi : (.wheelSpinDayG, i) ∈ detect thr eds) (hj : (.wheelSpinDayG, j) ∈ detect thr eds) :
    ∃ k n, i < k ∧ k < j ∧ eds[k]? = some (some (n + 1)) := by
  rw [wheel_spin_dayg_iff] at hi hj
  apply Classical.byContradiction
  intro hno
  have hm : ∀ x ∈ (eds.take j).drop (i + 1), x = none ∨ x = some 0 := by
    intro x hx
    obtain ⟨k, hik, hkj, hk⟩ := mem_between hx
    rcases x with _ | _ | n
    · exact Or.inl rfl
    · exact Or.inr rfl
    · exact absurd ⟨k, n, hik, hkj, hk⟩ hno
  have := zeroStreak_append_le (eds.take (i + 1)) _ hm
  rw [← take_split eds hij, zeroStreak_take_succ hi.1] at this
  simp only [wheelZeros] at hi hj
  omega

/-- **iterative fires once per stretch of edits**: between two fires there is a
zero-edit run. -/
theorem iterative_once (thr : Nat) (eds : List (Option Nat)) {i j : Nat} (hij : i < j)
    (hi : (.iterative, i) ∈ detect thr eds) (hj : (.iterative, j) ∈ detect thr eds) :
    ∃ k, i < k ∧ k < j ∧ eds[k]? = some (some 0) := by
  rw [iterative_iff] at hi hj
  obtain ⟨ei, hi1, hi2, hi3⟩ := hi
  obtain ⟨ej, -, -, hj3⟩ := hj
  apply Classical.byContradiction
  intro hno
  have hm : ∀ x ∈ (eds.take j).drop (i + 1), x = none ∨ ∃ n, x = some (n + 1) := by
    intro x hx
    obtain ⟨k, hik, hkj, hk⟩ := mem_between hx
    rcases x with _ | _ | n
    · exact Or.inl rfl
    · exact absurd ⟨k, hik, hkj, hk⟩ hno
    · exact Or.inr ⟨n, rfl⟩
  have := editRun_append_le (eds.take (i + 1)) _ hm
  rw [← take_split eds hij, editRun_take_succ hi1 hi2] at this
  omega

/-! ## Per playground (detect_run_triggers_by_playground) -/

def thresholdFor : Option String → Nat
  | some "CastleCrasherPlus" => 6
  | some "CoralReefRescue" => 5
  | some "RoverRescue" => 3
  | _ => 6

theorem length_dropWhile_le {α : Type} (p : α → Bool) : ∀ l : List α, (l.dropWhile p).length ≤ l.length
  | [] => by simp
  | a :: l => by
    simp only [List.dropWhile]
    split
    · exact Nat.le_succ_of_le (length_dropWhile_le p l)
    · simp

/-- Each stretch of one playground runs `detect` on its own, with its own threshold,
and its run indices shifted back to global ones. -/
def byPlaygroundGo (offset : Nat) : List (Option String × Option Nat) → List (Kind × Nat)
  | [] => []
  | r :: rs =>
    let same := fun (x : Option String × Option Nat) => decide (x.1 = r.1)
    let stretch := r :: rs.takeWhile same
    (detect (thresholdFor r.1) (stretch.map (·.2))).map (fun (k, i) => (k, offset + i)) ++
      byPlaygroundGo (offset + stretch.length) (rs.dropWhile same)
termination_by l => l.length
decreasing_by
  simp only [List.length_cons]
  have := length_dropWhile_le (fun (x : Option String × Option Nat) => decide (x.1 = r.1)) rs
  omega

def byPlayground (runs : List (Option String × Option Nat)) : List (Kind × Nat) :=
  byPlaygroundGo 0 runs

/-! ## Each playground stretch stands alone -/

abbrev Run := Option String × Option Nat

/-- A run ends a stretch when the next run is in another playground. -/
def Boundary (A B : List Run) : Prop := ∀ a ∈ A.getLast?, ∀ b ∈ B.head?, a.1 ≠ b.1

theorem all_of_dropWhile_nil {p : Run → Bool} :
    ∀ l : List Run, l.dropWhile p = [] → ∀ x ∈ l, p x = true
  | [], _ => by simp
  | a :: l, h => by
    simp only [List.dropWhile] at h
    split at h
    · rename_i ha
      intro x hx
      rcases List.mem_cons.1 hx with rfl | hx
      · exact ha
      · exact all_of_dropWhile_nil l h x hx
    · contradiction

theorem go_append : ∀ (n : Nat) (A B : List Run) (off : Nat), A.length = n → Boundary A B →
    byPlaygroundGo off (A ++ B) = byPlaygroundGo off A ++ byPlaygroundGo (off + A.length) B := by
  intro n
  induction n using Nat.strongRecOn with
  | _ n ih =>
  intro A B off hn hb
  match A with
  | [] => simp [byPlaygroundGo]
  | r :: rs =>
    let same := fun (x : Run) => decide (x.1 = r.1)
    have e1 : byPlaygroundGo off ((r :: rs) ++ B) =
        (detect (thresholdFor r.1) ((r :: (rs ++ B).takeWhile same).map (·.2))).map
          (fun (k, i) => (k, off + i)) ++
        byPlaygroundGo (off + (r :: (rs ++ B).takeWhile same).length) ((rs ++ B).dropWhile same) := by
      rw [List.cons_append, byPlaygroundGo]
    have e2 : byPlaygroundGo off (r :: rs) =
        (detect (thresholdFor r.1) ((r :: rs.takeWhile same).map (·.2))).map
          (fun (k, i) => (k, off + i)) ++
        byPlaygroundGo (off + (r :: rs.takeWhile same).length) (rs.dropWhile same) := by
      rw [byPlaygroundGo]
    rw [e1, e2, List.append_assoc]
    by_cases hall : ∀ x ∈ rs, same x = true
    · -- the stretch is all of A, and B starts in another playground
      have htw : rs.takeWhile same = rs := by
        simpa using List.takeWhile_append_of_pos (l₂ := []) hall
      have hdw : rs.dropWhile same = [] := by
        simpa using List.dropWhile_append_of_pos (l₂ := []) hall
      have hlast : ∀ a ∈ (r :: rs).getLast?, a.1 = r.1 := by
        intro a ha
        rcases List.mem_cons.1 (List.mem_of_getLast? ha) with rfl | ha
        · rfl
        · exact of_decide_eq_true (hall a ha)
      have hB : B.takeWhile same = [] ∧ B.dropWhile same = B := by
        cases B with
        | nil => simp
        | cons b B' =>
          obtain ⟨a, ha⟩ : ∃ a, (r :: rs).getLast? = some a :=
            ⟨_, List.getLast?_eq_some_getLast (l := r :: rs) (by simp)⟩
          have hne := hb a ha b rfl
          have : same b = false :=
            decide_eq_false (fun h => hne ((hlast a ha).trans h.symm))
          simp [this]
      rw [List.takeWhile_append_of_pos hall, List.dropWhile_append_of_pos hall, hB.1, hB.2, htw, hdw]
      simp [byPlaygroundGo]
    · -- the stretch ends inside A
      have hdw : (rs.dropWhile same).isEmpty = false := by
        cases h : rs.dropWhile same with
        | nil => exact absurd (all_of_dropWhile_nil rs h) hall
        | cons _ _ => rfl
      have htw : (rs.takeWhile same).length ≠ rs.length := by
        intro hlen
        have := congrArg List.length (List.takeWhile_append_dropWhile (p := same) (l := rs))
        rw [List.length_append] at this
        cases h : rs.dropWhile same with
        | nil => simp [h] at hdw
        | cons _ _ => rw [h] at this; simp at this; omega
      rw [List.takeWhile_append, List.dropWhile_append, hdw]
      simp only [htw, Bool.false_eq_true, ite_false]
      have hlen : (rs.dropWhile same).length < n := by
        have := length_dropWhile_le same rs
        simp at hn; omega
      have hb' : Boundary (rs.dropWhile same) B := by
        intro a ha b hb2
        apply hb a _ b hb2
        have hsplit : r :: rs = (r :: rs.takeWhile same) ++ rs.dropWhile same := by
          simp
        rw [hsplit, List.getLast?_append, ha]
        rfl
      rw [ih _ hlen (rs.dropWhile same) B _ rfl hb']
      congr 2
      have := congrArg List.length (List.takeWhile_append_dropWhile (p := same) (l := rs))
      rw [List.length_append] at this
      simp only [List.length_cons]
      congr 1
      omega

theorem go_shift : ∀ (n : Nat) (l : List Run) (off : Nat), l.length = n →
    byPlaygroundGo off l = (byPlaygroundGo 0 l).map (fun (k, i) => (k, off + i)) := by
  intro n
  induction n using Nat.strongRecOn with
  | _ n ih =>
  intro l off hn
  match l with
  | [] => simp [byPlaygroundGo]
  | r :: rs =>
    let same := fun (x : Run) => decide (x.1 = r.1)
    simp only [byPlaygroundGo]
    have hlen : (rs.dropWhile same).length < n := by
      have := length_dropWhile_le same rs
      simp at hn; omega
    rw [ih _ hlen _ (off + _) rfl, ih _ hlen _ (0 + _) rfl]
    simp [List.map_append, List.map_map, Function.comp_def, Nat.add_assoc]

/-- **Triggers in one playground stretch never depend on runs in another.** Split the
runs where the playground changes, and the triggers are those of each part, the
second part's run indices shifted by the first part's length. -/
theorem playground_locality (A B : List Run) (hb : Boundary A B) :
    byPlayground (A ++ B) =
      byPlayground A ++ (byPlayground B).map (fun (k, i) => (k, A.length + i)) := by
  unfold byPlayground
  rw [go_append _ A B 0 rfl hb, go_shift _ B (0 + A.length) rfl, Nat.zero_add]

end LearnerProofs.Triggers
