import LearnerProofs.AstBuilder

/-!
# Which stacks run (log_parser_delta_engine/liveness.py, split_stacks)

A top-level block is named by its position among the root's blocks (the Python uses
the element's identity). `loop` is the worklist in split_stacks: start from the
enabled hats, and each time a live stack calls a My Block, make that definition
live.

The theorems say the worklist finds exactly the stacks that can run: the hats, and
every definition reachable from them through calls (`Reach`). Nothing else is live,
nothing reachable is missed, and the fuel always suffices.
-/
namespace LearnerProofs.Liveness

open AstBuilder

def hatTypes : List String :=
  ["pg_events_when_started", "pg_events_when_broadcasted", "pg_events_when_bumper",
   "pg_events_when_timer", "pg_events_optical_detect_object", "pg_events_when_under_attack",
   "pg_events_when_level_up"]

def disabled (e : El) : Bool :=
  e.attr "disabled" == some "true" || e.attr "disabled" == some "1" ||
    !((e.attr "disabled-reasons").getD "").isEmpty

def mutationOf (e : El) : List (String × String) :=
  ((e.children.find? (·.tag == "mutation")).map (·.attrs)).getD []

/-- A definition keeps its mutation on the last procedures_prototype in its statements. -/
def protoHolder (e : El) : Option El :=
  (((e.children.filter (·.tag == "statement")).flatMap (·.children)).filter
    (·.attr "type" == some "procedures_prototype")).getLast?

def nonEmpty : Option String → Option String
  | some "" => none
  | x => x

/-- procedure_name. -/
def procName (e : El) : Option String :=
  if e.attr "type" == some "procedures_definition" then
    (protoHolder e).bind fun h => nonEmpty ((mutationOf h).lookup "proccode")
  else if e.attr "type" == some "procedures_call" then nonEmpty ((mutationOf e).lookup "proccode")
  else none

mutual
/-- executed_blocks: the block unless disabled, its statements and value inputs unless
disabled, and its next chain always. -/
def exec : El → List El
  | .mk tag attrs text cs =>
    let e : El := .mk tag attrs text cs
    (if disabled e then [] else [e]) ++ execConts (disabled e) false cs

def execConts (dis seenNext : Bool) : List El → List El
  | [] => []
  | (.mk t _ _ inner) :: rest =>
    (if t = "next" ∧ seenNext = false then firstBlock inner
     else if t = "statement" ∧ dis = false then firstBlock inner
     else if t = "value" ∧ dis = false then valueBlock inner
     else []) ++ execConts dis (seenNext || t == "next") rest

/-- child_block: the first <block> in a container. -/
def firstBlock : List El → List El
  | [] => []
  | c :: cs => if c.tag = "block" then exec c else firstBlock cs

/-- value_input when it is a block: the first enabled <block>. -/
def valueBlock : List El → List El
  | [] => []
  | c :: cs => if c.tag = "block" ∧ disabled c = false then exec c else valueBlock cs
end

variable (tops : List El)

def top (i : Nat) : El := tops.getD i default

def isHat (e : El) : Bool :=
  match e.attr "type" with
  | some t => hatTypes.contains t && !disabled e
  | none => false

def hats : List Nat := (List.range tops.length).filter (fun i => isHat (top tops i))

/-- The first enabled definition with this name (definitions.setdefault). -/
def defIdx (nm : String) : Option Nat :=
  (List.range tops.length).find? fun i =>
    (top tops i).attr "type" == some "procedures_definition" && !disabled (top tops i) &&
      procName (top tops i) == some nm

/-- The definitions stack `i` calls. -/
def callees (i : Nat) : List Nat :=
  (exec (top tops i)).filterMap fun c =>
    if c.attr "type" == some "procedures_call" then (procName c).bind (defIdx tops) else none

/-- Add each callee not already live, in order. Returns (live, the ones added). -/
def addNew : List Nat → List Nat → List Nat × List Nat
  | live, [] => (live, [])
  | live, j :: js =>
    if j ∈ live then addNew live js
    else ((addNew (live ++ [j]) js).1, j :: (addNew (live ++ [j]) js).2)

def loop : Nat → List Nat → List Nat → List Nat
  | 0, live, _ => live
  | _, live, [] => live
  | f + 1, live, i :: pend =>
    let r := addNew live (callees tops i)
    loop f r.1 (r.2 ++ pend)

def live : List Nat :=
  loop tops (2 * tops.length + 1) (hats tops) (hats tops)

/-- split_stacks: (active, orphaned) as positions among the top-level blocks. -/
def split (root : El) : List Nat × List Nat :=
  let tops := root.children.filter (·.tag == "block")
  ((List.range tops.length).filter (· ∈ live tops), (List.range tops.length).filter (· ∉ live tops))

/-! ## The stacks that can run -/

inductive Reach : Nat → Prop
  | hat {i} : i ∈ hats tops → Reach i
  | call {i j} : Reach i → j ∈ callees tops i → Reach j

theorem addNew_spec : ∀ (js live : List Nat),
    (addNew live js).1 = live ++ (addNew live js).2 ∧
    (∀ x ∈ (addNew live js).2, x ∈ js ∧ x ∉ live) ∧
    (addNew live js).2.Nodup ∧
    (∀ j ∈ js, j ∈ (addNew live js).1)
  | [], live => by simp [addNew]
  | j :: js, live => by
    by_cases hj : j ∈ live
    · obtain ⟨h1, h2, h3, h4⟩ := addNew_spec js live
      simp only [addNew, hj, ite_true]
      refine ⟨h1, fun x hx => ⟨List.mem_cons_of_mem _ (h2 x hx).1, (h2 x hx).2⟩, h3, ?_⟩
      intro k hk
      rcases List.mem_cons.1 hk with rfl | hk
      · rw [h1]; exact List.mem_append_left _ hj
      · exact h4 k hk
    · obtain ⟨h1, h2, h3, h4⟩ := addNew_spec js (live ++ [j])
      simp only [addNew, hj, ite_false]
      refine ⟨by rw [h1]; simp, ?_, ?_, ?_⟩
      · intro x hx
        rcases List.mem_cons.1 hx with rfl | hx
        · exact ⟨List.mem_cons_self .., hj⟩
        · have := h2 x hx
          exact ⟨List.mem_cons_of_mem _ this.1, fun h => this.2 (List.mem_append_left _ h)⟩
      · refine List.nodup_cons.2 ⟨fun h => (h2 j h).2 (by simp), h3⟩
      · intro k hk
        rcases List.mem_cons.1 hk with rfl | hk
        · rw [h1]; simp
        · exact h4 k hk

/-- **Sound**: every live stack is a hat or reachable from one through calls. -/
theorem loop_sound : ∀ (f : Nat) (lv pend : List Nat),
    (∀ i ∈ lv, Reach tops i) → (∀ i ∈ pend, i ∈ lv) → ∀ i ∈ loop tops f lv pend, Reach tops i
  | 0, lv, _, h, _ => by simpa [loop] using h
  | f + 1, lv, [], h, _ => by simpa [loop] using h
  | f + 1, lv, i :: pend, h, hp => by
    simp only [loop]
    obtain ⟨h1, h2, -, -⟩ := addNew_spec (callees tops i) lv
    apply loop_sound f
    · intro x hx
      rw [h1] at hx
      rcases List.mem_append.1 hx with hx | hx
      · exact h x hx
      · exact Reach.call (h i (hp i (List.mem_cons_self ..))) (h2 x hx).1
    · intro x hx
      rw [h1]
      rcases List.mem_append.1 hx with hx | hx
      · exact List.mem_append_right _ hx
      · exact List.mem_append_left _ (hp x (List.mem_cons_of_mem _ hx))

theorem defIdx_lt {nm : String} {j : Nat} (h : defIdx tops nm = some j) : j < tops.length := by
  have := List.mem_of_find?_eq_some h
  simpa using this

theorem callees_lt {i j : Nat} (h : j ∈ callees tops i) : j < tops.length := by
  simp only [callees, List.mem_filterMap] at h
  obtain ⟨c, -, hc⟩ := h
  split at hc
  · cases hn : procName c with
    | none => simp [hn] at hc
    | some nm => simp only [hn, Option.bind_some] at hc; exact defIdx_lt tops hc
  · contradiction

/-- **Complete**: with enough fuel the result holds every hat and every definition a
live stack calls. -/
theorem loop_closed : ∀ (f : Nat) (lv pend : List Nat),
    lv.Nodup → (∀ i ∈ lv, i < tops.length) → (∀ i ∈ pend, i ∈ lv) →
    (∀ i ∈ lv, i ∉ pend → ∀ j ∈ callees tops i, j ∈ lv) →
    2 * (tops.length - lv.length) + pend.length ≤ f →
    (∀ i ∈ lv, i ∈ loop tops f lv pend) ∧
    (∀ i ∈ loop tops f lv pend, ∀ j ∈ callees tops i, j ∈ loop tops f lv pend)
  | 0, lv, pend, _, _, _, hc, hf => by
    have : pend = [] := List.eq_nil_of_length_eq_zero (by omega)
    subst this
    exact ⟨fun i hi => by simpa [loop] using hi,
      fun i hi j hj => by simp only [loop] at hi ⊢; exact hc i hi (by simp) j hj⟩
  | f + 1, lv, [], _, _, _, hc, _ =>
    ⟨fun i hi => by simpa [loop] using hi,
      fun i hi j hj => by simp only [loop] at hi ⊢; exact hc i hi (by simp) j hj⟩
  | f + 1, lv, i :: pend, hnd, hlt, hp, hc, hf => by
    simp only [loop]
    obtain ⟨h1, h2, h3, h4⟩ := addNew_spec (callees tops i) lv
    generalize hr : addNew lv (callees tops i) = r at h1 h2 h3 h4
    have hnd' : r.1.Nodup := by
      rw [h1, List.nodup_append]
      exact ⟨hnd, h3, fun x hx y hy hxy => (h2 y hy).2 (hxy ▸ hx)⟩
    have hlt' : ∀ x ∈ r.1, x < tops.length := by
      intro x hx; rw [h1] at hx
      rcases List.mem_append.1 hx with hx | hx
      · exact hlt x hx
      · exact callees_lt tops (h2 x hx).1
    have hlen : r.1.length ≤ tops.length := by
      have := List.Nodup.length_le_of_subset hnd' (l₂ := List.range tops.length)
        (fun x hx => List.mem_range.2 (hlt' x hx))
      simpa using this
    have hk : r.1.length = lv.length + r.2.length := by rw [h1, List.length_append]
    obtain ⟨ih1, ih2⟩ := loop_closed f r.1 (r.2 ++ pend) hnd' hlt'
      (by
        intro x hx; rw [h1]
        rcases List.mem_append.1 hx with hx | hx
        · exact List.mem_append_right _ hx
        · exact List.mem_append_left _ (hp x (List.mem_cons_of_mem _ hx)))
      (by
        intro x hx hxp j hj
        by_cases hxi : x = i
        · subst hxi; exact h4 j hj
        · rw [h1] at hx
          rcases List.mem_append.1 hx with hx | hx
          · rw [h1]
            refine List.mem_append_left _ (hc x hx ?_ j hj)
            intro hm
            rcases List.mem_cons.1 hm with hm | hm
            · exact hxi hm
            · exact hxp (List.mem_append_right _ hm)
          · exact absurd (List.mem_append_left _ hx) hxp)
      (by simp only [List.length_append, List.length_cons] at hf ⊢; omega)
    exact ⟨fun x hx => ih1 x (by rw [h1]; exact List.mem_append_left _ hx), ih2⟩

theorem hats_nodup : (hats tops).Nodup := List.nodup_range.filter _

/-- **The live stacks are exactly the reachable ones.** -/
theorem live_iff (i : Nat) : i ∈ live tops ↔ Reach tops i := by
  have hlt : ∀ i ∈ hats tops, i < tops.length := fun i hi => by
    simp only [hats, List.mem_filter, List.mem_range] at hi; exact hi.1
  obtain ⟨hall, hclosed⟩ := loop_closed tops (2 * tops.length + 1) (hats tops) (hats tops)
    (hats_nodup tops) hlt (fun i hi => hi) (fun i hi hn => absurd hi hn)
    (by
      have := List.Nodup.length_le_of_subset (hats_nodup tops) (l₂ := List.range tops.length)
        (fun x hx => List.mem_range.2 (hlt x hx))
      simp at this; omega)
  constructor
  · exact loop_sound tops _ _ _ (fun i hi => Reach.hat hi) (fun i hi => hi) i
  · intro h
    induction h with
    | hat hi => exact hall _ hi
    | call _ hj ih => exact hclosed _ ih _ hj

end LearnerProofs.Liveness
