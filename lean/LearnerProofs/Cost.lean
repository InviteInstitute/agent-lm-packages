/-!
# The edit cost model (learner_models/distance.py, VexConfig)

A node is the workspace root or a block with its connection, type and fields
(`AptedNode`). The costs are parameters so the theorems say which settings keep the
model sound, and `vex` is the one constants.py sets.

APTED itself is not modelled. These are the conditions on the node costs that the
tree distance relies on: rename is symmetric, zero only on equal nodes, never more
than an insert or a delete, and obeys the triangle inequality.
-/
namespace LearnerProofs.Cost

inductive Node (C T F : Type) where
  | workspace
  | block (conn : C) (ty : T) (fields : F)
  deriving DecidableEq

structure Costs where
  insert : Nat
  delete : Nat
  edge : Nat
  field : Nat
  type : Nat
  never : Nat

/-- constants.py. `never` is _NEVER (1e9). -/
def vex : Costs := ⟨1, 1, 1, 1, 1, 1000000000⟩

variable {C T F : Type} [DecidableEq C] [DecidableEq T] [DecidableEq F]

/-- VexConfig.rename: the largest of the changes the rename covers. -/
def rename (k : Costs) : Node C T F → Node C T F → Nat
  | .workspace, .workspace => 0
  | .workspace, .block .. => k.never
  | .block .., .workspace => k.never
  | .block c1 t1 f1, .block c2 t2 f2 =>
    max (if c1 = c2 then 0 else k.edge)
        (if t1 = t2 ∧ f1 = f2 then 0 else if t1 = t2 then k.field else k.type)

def insertCost (k : Costs) : Node C T F → Nat
  | .workspace => k.never
  | .block .. => k.insert

def deleteCost (k : Costs) : Node C T F → Nat
  | .workspace => k.never
  | .block .. => k.delete

theorem rename_self (k : Costs) (a : Node C T F) : rename k a a = 0 := by
  cases a <;> simp [rename]

theorem rename_comm (k : Costs) (a b : Node C T F) : rename k a b = rename k b a := by
  cases a <;> cases b <;> simp only [rename]
  rename_i c1 t1 f1 c2 t2 f2
  simp only [eq_comm (a := c1), eq_comm (a := t1), eq_comm (a := f1)]

/-- With every cost positive, a rename is free only between equal nodes. -/
theorem rename_eq_zero (k : Costs) (he : 0 < k.edge) (hf : 0 < k.field) (ht : 0 < k.type)
    (hn : 0 < k.never) (a b : Node C T F) : rename k a b = 0 ↔ a = b := by
  constructor
  · intro h
    cases a <;> cases b <;> simp only [rename] at h
    · rfl
    · omega
    · omega
    · rename_i c1 t1 f1 c2 t2 f2
      by_cases hc : c1 = c2 <;> by_cases ht' : t1 = t2 <;> by_cases hf' : f1 = f2 <;>
        simp_all [Nat.max_def] <;> split at h <;> omega
  · rintro rfl; exact rename_self k a

/-- The check at import in distance.py: no rename costs more than an insert or a delete. -/
theorem rename_le_insert_delete (k : Costs) (he : k.edge ≤ min k.insert k.delete)
    (hf : k.field ≤ min k.insert k.delete) (ht : k.type ≤ min k.insert k.delete)
    (c1 c2 : C) (t1 t2 : T) (f1 f2 : F) :
    rename k (.block c1 t1 f1) (.block c2 t2 f2) ≤ min k.insert k.delete := by
  simp only [rename]
  refine Nat.max_le.2 ⟨?_, ?_⟩ <;> (repeat' split) <;> omega

/-- The workspace costs `never`, and nothing costs more. -/
theorem rename_le_never (k : Costs) (he : k.edge ≤ k.never) (hf : k.field ≤ k.never)
    (ht : k.type ≤ k.never) (a b : Node C T F) : rename k a b ≤ k.never := by
  cases a <;> cases b <;> simp only [rename]
  all_goals first
    | omega
    | (refine Nat.max_le.2 ⟨?_, ?_⟩ <;> (repeat' split) <;> omega)

theorem edge_triangle (k : Costs) (c1 c2 c3 : C) :
    (if c1 = c3 then 0 else k.edge) ≤
      (if c1 = c2 then 0 else k.edge) + (if c2 = c3 then 0 else k.edge) := by
  by_cases h12 : c1 = c2 <;> by_cases h23 : c2 = c3
  · subst h12 h23; simp
  · subst h12; simp [h23]
  · subst h23; simp [h12]
  · by_cases h13 : c1 = c3 <;> simp [h12, h23, h13]

theorem label_triangle (k : Costs) (hft : k.field ≤ 2 * k.type)
    (t1 t2 t3 : T) (f1 f2 f3 : F) :
    (if t1 = t3 ∧ f1 = f3 then 0 else if t1 = t3 then k.field else k.type) ≤
      (if t1 = t2 ∧ f1 = f2 then 0 else if t1 = t2 then k.field else k.type) +
      (if t2 = t3 ∧ f2 = f3 then 0 else if t2 = t3 then k.field else k.type) := by
  by_cases s12 : t1 = t2 <;> by_cases s23 : t2 = t3
  · subst s12 s23
    by_cases g12 : f1 = f2 <;> by_cases g23 : f2 = f3
    · subst g12 g23; simp
    · subst g12; simp [g23]
    · subst g23; simp [g12]
    · by_cases g13 : f1 = f3 <;> simp [g12, g23, g13]
  · subst s12; simp only [s23, false_and, ite_false]
    by_cases g12 : f1 = f2 <;> simp [g12] <;> omega
  · subst s23; simp only [s12, false_and, ite_false]
    by_cases g23 : f2 = f3 <;> simp [g23] <;> omega
  · simp only [s12, s23, false_and, ite_false]
    by_cases s13 : t1 = t3 <;> by_cases g13 : f1 = f3 <;> simp [s13, g13] <;> omega

/-- **The triangle inequality holds when a field change costs at most two type
changes.** (It holds for `vex`, see `vex_triangle`.) -/
theorem triangle (k : Costs) (hft : k.field ≤ 2 * k.type)
    (he : k.edge ≤ k.never) (hf : k.field ≤ k.never) (ht : k.type ≤ k.never)
    (a b c : Node C T F) : rename k a c ≤ rename k a b + rename k b c := by
  have hab := rename_le_never k he hf ht a b
  have hbc := rename_le_never k he hf ht b c
  have hac := rename_le_never k he hf ht a c
  cases a <;> cases b <;> cases c
  case block.block.block c1 t1 f1 c2 t2 f2 c3 t3 f3 =>
    simp only [rename]
    have e := edge_triangle k c1 c2 c3
    have l := label_triangle k hft t1 t2 t3 f1 f2 f3
    refine Nat.max_le.2 ⟨?_, ?_⟩
    · exact Nat.le_trans e (Nat.add_le_add (Nat.le_max_left ..) (Nat.le_max_left ..))
    · exact Nat.le_trans l (Nat.add_le_add (Nat.le_max_right ..) (Nat.le_max_right ..))
  all_goals (simp only [rename] at *; omega)

/-- **And only then**: when a field change costs more than two type changes, renaming
a block's fields directly costs more than going through a block of another type. -/
theorem triangle_fails (k : Costs) (h : 2 * k.type < k.field) :
    rename k (.block () false false) (.block () false true) >
      rename k (.block () false false) (.block () true false) +
      rename k (.block () true false) (.block () false true : Node Unit Bool Bool) := by
  simp [rename]
  omega

theorem vex_triangle (a b c : Node C T F) : rename vex a c ≤ rename vex a b + rename vex b c :=
  triangle vex (by decide) (by decide) (by decide) (by decide) a b c

theorem vex_rename_eq_zero (a b : Node C T F) : rename vex a b = 0 ↔ a = b :=
  rename_eq_zero vex (by decide) (by decide) (by decide) (by decide) a b

end LearnerProofs.Cost
