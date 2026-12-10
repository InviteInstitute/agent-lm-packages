import LearnerProofs.Liveness

/-!
# The tree run scoring diffs (learner_models/scoring_ast.py)

`scoreTops` is scoring_ast on a workspace's top-level blocks: keep the live stacks,
drop disabled and comment blocks with their next chain moved up (`drop`), copy the
shadow values and procedure names onto their blocks as fields (`addFields`), then
build the AST.
-/
namespace LearnerProofs.ScoringAst

open AstBuilder Liveness

def commentTypes : List String := ["aim_other_comment", "comment_multiline"]

def isComment (e : El) : Bool :=
  match e.attr "type" with
  | some t => commentTypes.contains t
  | none => false

/-- A block that does nothing: disabled, or a comment. -/
def inert (e : El) : Bool := e.tag == "block" && (disabled e || isComment e)

mutual
/-- _drop_inert: each inert block leaves its container, and the block after it (or
what replaces that block, if it is inert too) is appended to the container. -/
def drop : El → El
  | .mk t a x cs => .mk t a x (keep cs ++ spliced cs)

def keep : List El → List El
  | [] => []
  | c :: cs => (if inert c then [] else [drop c]) ++ keep cs

def spliced : List El → List El
  | [] => []
  | c :: cs => (if inert c then after c else []) ++ spliced cs

/-- What takes an inert block's place: next_block, resolved. -/
def after : El → List El
  | .mk _ _ _ cs => afterIn cs

def afterIn : List El → List El
  | [] => []
  | (.mk t _ _ inner) :: cs => if t = "next" then firstOf inner else afterIn cs

def firstOf : List El → List El
  | [] => []
  | b :: bs => if b.tag = "block" then (if inert b then after b else [drop b]) else firstOf bs
end

/-! ## Typed-in values and procedure names -/

def hasEnabledBlock (cs : List El) : Bool := cs.any (fun b => b.tag == "block" && !disabled b)

def slotName (c : El) : String := (c.attr "name").getD "None"

def fieldEntries (pre : String) (cs : List El) : List (String × String) :=
  cs.filterMap fun c =>
    if c.tag = "field" then
      match c.attr "name" with
      | some n => if n = "" then none else some (pre ++ "." ++ n, c.text)
      | none => none
    else none

mutual
/-- _shadow_fields. The Python's stack pops the last nested shadow first, so the
nested ones are visited last to first. -/
def shadowVisit (pre : String) : El → List (String × String)
  | .mk _ _ _ cs => fieldEntries pre cs ++ nestedRev pre cs

def nestedRev (pre : String) : List El → List (String × String)
  | [] => []
  | (.mk t a x inner) :: cs =>
    nestedRev pre cs ++
      (if t = "value" ∧ hasEnabledBlock inner = false then
        firstShadow (pre ++ "." ++ slotName (.mk t a x inner)) inner else [])

def firstShadow (pre : String) : List El → List (String × String)
  | [] => []
  | s :: ss => if s.tag = "shadow" then shadowVisit pre s else firstShadow pre ss
end

def valueFields : List El → List (String × String)
  | [] => []
  | (.mk t a x inner) :: cs =>
    (if t = "value" ∧ hasEnabledBlock inner = false then firstShadow (slotName (.mk t a x inner)) inner
     else []) ++ valueFields cs

/-- The fields scoring_ast adds to a block: PROCCODE, then each shadow's values. -/
def newFields (e : El) : List (String × String) :=
  (match procName e with
   | some n => [("PROCCODE", n)]
   | none => []) ++ valueFields e.children

mutual
def addFields : El → El
  | .mk t a x cs =>
    .mk t a x (addList cs ++
      (if t = "block" then (newFields (.mk t a x cs)).map (fun kv => El.mk "field" [("name", kv.1)] kv.2 [])
       else []))

def addList : List El → List El
  | [] => []
  | c :: cs => addFields c :: addList cs
end

/-! ## scoring_ast -/

/-- The live stacks, in document order. -/
def activeOf (tops : List El) : List El :=
  ((List.range tops.length).filter (· ∈ live tops)).map (top tops)

def scoreActive (active : List El) : Ast :=
  stackBuild vexGen (addFields (drop (.mk "xml" [] "" active)))

def scoreTops (tops : List El) : Ast := scoreActive (activeOf tops)

def scoringAst (root : El) : Ast := scoreTops (root.children.filter (·.tag == "block"))

/-- **Only live code counts**: the score reads nothing but the live stacks, which
`Liveness.live_iff` pins down exactly. -/
theorem only_live_code (tops tops' : List El) (h : activeOf tops = activeOf tops') :
    scoreTops tops = scoreTops tops' := by
  simp only [scoreTops, h]

/-! ## No disabled or comment block reaches the builder -/

mutual
/-- Every block under this element is neither disabled nor a comment. -/
def Clean : El → Prop
  | .mk _ _ _ cs => CleanList cs
def CleanList : List El → Prop
  | [] => True
  | c :: cs => inert c = false ∧ Clean c ∧ CleanList cs
end

theorem cleanList_append : ∀ l m : List El, CleanList (l ++ m) ↔ CleanList l ∧ CleanList m
  | [], m => by simp [CleanList]
  | c :: l, m => by simp only [List.cons_append, CleanList, cleanList_append l m, and_assoc]

theorem cleanList_single (c : El) : CleanList [c] ↔ inert c = false ∧ Clean c := by
  simp [CleanList]

theorem drop_inert (e : El) : inert (drop e) = inert e := by
  cases e; simp only [drop]; rfl

mutual
theorem drop_clean : ∀ e : El, Clean (drop e)
  | .mk t a x cs => by
    simp only [drop, Clean, cleanList_append]; exact ⟨keep_clean cs, spliced_clean cs⟩
theorem keep_clean : ∀ cs : List El, CleanList (keep cs)
  | [] => by simp [keep, CleanList]
  | c :: cs => by
    simp only [keep, cleanList_append]
    refine ⟨?_, keep_clean cs⟩
    split
    · simp [CleanList]
    · rename_i h; rw [cleanList_single, drop_inert]; exact ⟨by simpa using h, drop_clean c⟩
theorem spliced_clean : ∀ cs : List El, CleanList (spliced cs)
  | [] => by simp [spliced, CleanList]
  | c :: cs => by
    simp only [spliced, cleanList_append]
    refine ⟨?_, spliced_clean cs⟩
    split
    · exact after_clean c
    · simp [CleanList]
theorem after_clean : ∀ e : El, CleanList (after e)
  | .mk _ _ _ cs => by simp only [after]; exact afterIn_clean cs
theorem afterIn_clean : ∀ cs : List El, CleanList (afterIn cs)
  | [] => by simp [afterIn, CleanList]
  | (.mk t _ _ inner) :: cs => by
    simp only [afterIn]
    split
    · exact firstOf_clean inner
    · exact afterIn_clean cs
theorem firstOf_clean : ∀ bs : List El, CleanList (firstOf bs)
  | [] => by simp [firstOf, CleanList]
  | b :: bs => by
    simp only [firstOf]
    split
    · split
      · exact after_clean b
      · rename_i h; rw [cleanList_single, drop_inert]; exact ⟨by simpa using h, drop_clean b⟩
    · exact firstOf_clean bs
end

theorem addFields_inert (e : El) : inert (addFields e) = inert e := by
  cases e; simp only [addFields]; rfl

theorem fields_clean (kvs : List (String × String)) :
    CleanList (kvs.map (fun kv => El.mk "field" [("name", kv.1)] kv.2 [])) := by
  induction kvs with
  | nil => simp [CleanList]
  | cons kv kvs ih => exact ⟨by simp [inert, El.tag], by simp [Clean, CleanList], ih⟩

mutual
theorem addFields_clean : ∀ e : El, Clean e → Clean (addFields e)
  | .mk t a x cs, h => by
    simp only [addFields, Clean, cleanList_append] at h ⊢
    refine ⟨addList_clean cs h, ?_⟩
    split
    · exact fields_clean _
    · simp [CleanList]
theorem addList_clean : ∀ cs : List El, CleanList cs → CleanList (addList cs)
  | [], _ => by simp [addList, CleanList]
  | c :: cs, ⟨h1, h2, h3⟩ => by
    simp only [addList, CleanList]
    exact ⟨by rw [addFields_inert]; exact h1, addFields_clean c h2, addList_clean cs h3⟩
end

/-- **No disabled or comment block reaches the AST builder**: the tree scoring_ast
hands to root_to_block_ast has none, at any depth. -/
theorem scored_tree_clean (active : List El) :
    Clean (addFields (drop (.mk "xml" [] "" active))) :=
  addFields_clean _ (drop_clean _)

end LearnerProofs.ScoringAst
