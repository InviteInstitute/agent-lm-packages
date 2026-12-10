import LearnerProofs.Liveness

/-!
# The tree run scoring diffs (learner_models/scoring_ast.py)

`scoreTops` is scoring_ast on a workspace's top-level blocks: keep the live stacks,
drop disabled and comment blocks with their next chain moved up (`drop`), then build
the AST. The builder itself copies shadow values and procedure names onto their
blocks (`AstBuilder.fieldsOf`), so this tree and xml_to_block_ast's agree on fields.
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

/-! ## scoring_ast -/

/-- The live stacks, in document order. -/
def activeOf (tops : List El) : List El :=
  ((List.range tops.length).filter (· ∈ live tops)).map (top tops)

def scoreActive (active : List El) : Ast :=
  stackBuild vexGen (drop (.mk "xml" [] "" active))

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

/-- **No disabled or comment block reaches the AST builder**: the tree scoring_ast
hands to root_to_block_ast has none, at any depth. -/
theorem scored_tree_clean (active : List El) : Clean (drop (.mk "xml" [] "" active)) :=
  drop_clean _

/-! ## No discrepancy with xml_to_block_ast -/

theorem spliced_nil : ∀ cs : List El, CleanList cs → spliced cs = []
  | [], _ => by simp [spliced]
  | c :: cs, ⟨h1, _, h3⟩ => by simp [spliced, h1, spliced_nil cs h3]

mutual
theorem drop_id : ∀ e : El, Clean e → drop e = e
  | .mk t a x cs, h => by
    simp only [Clean] at h
    simp only [drop, keep_id cs h, spliced_nil cs h, List.append_nil]
theorem keep_id : ∀ cs : List El, CleanList cs → keep cs = cs
  | [], _ => by simp [keep]
  | c :: cs, ⟨h1, h2, h3⟩ => by
    simp only [keep, h1, Bool.false_eq_true, ite_false, drop_id c h2, keep_id cs h3]
    rfl
end

theorem activeOf_all (tops : List El) (h : ∀ i < tops.length, i ∈ live tops) :
    activeOf tops = tops := by
  unfold activeOf
  rw [List.filter_eq_self.2 (fun i hi => by simpa using h i (List.mem_range.1 hi))]
  apply List.ext_getElem (by simp)
  intro i h1 h2
  simp [top, List.getElem?_eq_getElem h2]

/-- **No discrepancy**: when every stack runs and no block is disabled or a comment,
scoring_ast and xml_to_block_ast build the same AST, typed-in values included. They
differ only by the code that does not run. -/
theorem scoring_eq_plain (root : El)
    (hlive : ∀ i < (root.children.filter (·.tag == "block")).length,
      i ∈ live (root.children.filter (·.tag == "block")))
    (hclean : CleanList (root.children.filter (·.tag == "block"))) :
    scoringAst root = stackBuild vexGen root := by
  unfold scoringAst scoreTops scoreActive
  rw [activeOf_all _ hlive, drop_id (.mk "xml" [] "" _) hclean]
  cases root with
  | mk t a x cs =>
    have : ∀ c : El, (decide (c.tag = "block") && c.tag == "block") = decide (c.tag = "block") := by
      intro c; by_cases h : c.tag = "block" <;> simp [h]
    simp only [stackBuild, El.children, List.filter_filter, this]


end LearnerProofs.ScoringAst
