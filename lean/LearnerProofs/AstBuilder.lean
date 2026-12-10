import Std.Data.String.ToNat

/-!
# The block AST (learner_models/ast_builder.py, root_to_block_ast)

An XML element is a tag, its attributes, its text and its children, with namespaces
already stripped. `build` is root_to_block_ast with keep_shadow off, which is how
every caller uses it.

The Python walks with an explicit stack and says the order is the recursive
pre-order. `walkBlock` is that recursive version, `stackBuild` is the Python's stack
walk, and `stackBuild_eq_build` proves they build the same AST.

The theorems say the result is a forest, so ast_to_apted_tree builds every block
once and never loops: node ids are distinct, every node is a root or the target of
exactly one edge, and every edge runs from a node registered earlier to one
registered later.

Generated ids come from `gen`. The proofs only ask that different numbers give
different ids, and `vexGen` ("generated_{n}", the Python's) does (`vexGen_injective`).
-/
namespace LearnerProofs.AstBuilder

inductive El where
  | mk (tag : String) (attrs : List (String × String)) (text : String) (children : List El)
  deriving Repr, Inhabited

def El.tag : El → String | .mk t _ _ _ => t
def El.attrs : El → List (String × String) | .mk _ a _ _ => a
def El.text : El → String | .mk _ _ x _ => x
def El.children : El → List El | .mk _ _ _ c => c
def El.attr (e : El) (k : String) : Option String := e.attrs.lookup k

structure Edge where
  source : String
  target : String
  edgeType : String
  slot : Option String
  order : Nat
  deriving DecidableEq, Repr

structure Node where
  id : String
  type : String
  fields : List (String × String)
  deriving DecidableEq, Repr

structure Ast where
  nodes : List Node
  edges : List Edge
  roots : List String
  deriving Repr

def Ast.empty : Ast := ⟨[], [], []⟩

def Ast.ids (a : Ast) : List String := a.nodes.map (·.id)

/-- Python dict assignment: a repeated name keeps its first place and its last value. -/
def setField (fs : List (String × String)) (k v : String) : List (String × String) :=
  if fs.any (·.1 == k) then fs.map (fun p => if p.1 = k then (k, v) else p) else fs ++ [(k, v)]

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

/-! ## Typed-in values and procedure names (_typed_in_fields) -/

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

/-- _get_block_node_info's fields: _get_immediate_fields, then _typed_in_fields. Python's strip also drops Unicode spaces, trimAscii only ASCII
ones, so the cross-check types ASCII only. -/
def fieldsOf (e : El) : List (String × String) :=
  (newFields e).foldl (fun fs kv => setField fs kv.1 kv.2.trimAscii.toString)
    (e.children.foldl (fun fs c =>
      match c.tag, c.attr "name" with
      | "field", some n => if n = "" then fs else setField fs n c.text.trimAscii.toString
      | _, _ => fs) [])

/-- The while loop in register: gen n, gen (n + 1), ... until one is free. -/
def pick (gen : Nat → String) (taken : List String) (n : Nat) : Nat → String
  | 0 => gen n
  | fuel + 1 => if gen n ∈ taken then pick gen taken (n + 1) fuel else gen n

def register (gen : Nat → String) (a : Ast) (e : El) : String :=
  match e.attr "id" with
  | some bid => if bid ≠ "" ∧ bid ∉ a.ids then bid else pick gen a.ids a.nodes.length (a.nodes.length + 1)
  | none => pick gen a.ids a.nodes.length (a.nodes.length + 1)

def isContainer (tag : String) : Bool := tag == "next" || tag == "statement" || tag == "value"

def slotOf (c : El) : Option String := if c.tag = "next" then none else c.attr "name"

def addNode (a : Ast) (bid : String) (e : El) : Ast :=
  { a with nodes := a.nodes ++ [({ id := bid, type := (e.attr "type").getD "unknown", fields := fieldsOf e } : Node)] }

/-- A root, or the edge from its parent (source, connection, slot, order). -/
def link (a : Ast) (bid : String) : Option (String × String × Option String × Nat) → Ast
  | none => { a with roots := a.roots ++ [bid] }
  | some (p, et, slot, ord) =>
    { a with edges := a.edges ++ [({ source := p, target := bid, edgeType := et, slot := slot, order := ord } : Edge)] }

mutual
/-- Register a block, link it to its parent, then walk what hangs off it. -/
def walkBlock (gen : Nat → String) (a : Ast) (parent : Option (String × String × Option String × Nat)) :
    El → Ast
  | .mk tag attrs text children =>
    walkContainers gen
      (link (addNode a (register gen a (.mk tag attrs text children)) (.mk tag attrs text children))
        (register gen a (.mk tag attrs text children)) parent)
      (register gen a (.mk tag attrs text children)) children

/-- The next/statement/value containers of block `bid`, in document order. -/
def walkContainers (gen : Nat → String) (a : Ast) (bid : String) : List El → Ast
  | [] => a
  | (.mk tag attrs text inner) :: cs =>
    let c : El := .mk tag attrs text inner
    let a := if isContainer tag then walkNested gen a bid tag (slotOf c) 0 inner else a
    walkContainers gen a bid cs

/-- The blocks inside one container. `i` counts blocks only, like enumerate over
_find_child_blocks. -/
def walkNested (gen : Nat → String) (a : Ast) (bid tag : String) (slot : Option String) (i : Nat) :
    List El → Ast
  | [] => a
  | b :: bs =>
    if b.tag = "block" then walkNested gen (walkBlock gen a (some (bid, tag, slot, i)) b) bid tag slot (i + 1) bs
    else walkNested gen a bid tag slot i bs
end

/-- root_to_block_ast(root). -/
def build (gen : Nat → String) (root : El) : Ast :=
  root.children.foldl (fun a c => if c.tag = "block" then walkBlock gen a none c else a) Ast.empty

/-! ## Fresh ids -/

theorem pick_mem_or_all (gen : Nat → String) (taken : List String) :
    ∀ (fuel n : Nat), pick gen taken n fuel ∉ taken ∨ ∀ k < fuel, gen (n + k) ∈ taken
  | 0, n => Or.inr (fun k hk => absurd hk (Nat.not_lt_zero k))
  | fuel + 1, n => by
    simp only [pick]
    split
    · rename_i h
      rcases pick_mem_or_all gen taken fuel (n + 1) with h' | h'
      · exact Or.inl h'
      · refine Or.inr (fun k hk => ?_)
        cases k with
        | zero => simpa using h
        | succ k =>
          have := h' k (by omega)
          rwa [Nat.add_assoc, Nat.add_comm 1 k] at this
    · exact Or.inl ‹_›

/-- Pigeonhole: `taken.length + 1` distinct candidates cannot all be taken. -/
theorem pick_fresh (gen : Nat → String) (hgen : ∀ a b, gen a = gen b → a = b)
    (taken : List String) (n : Nat) : pick gen taken n (taken.length + 1) ∉ taken := by
  rcases pick_mem_or_all gen taken (taken.length + 1) n with h | h
  · exact h
  · exfalso
    have hnd : ((List.range (taken.length + 1)).map (fun k => gen (n + k))).Nodup := by
      unfold List.Nodup; rw [List.pairwise_map]
      exact List.nodup_range.imp (fun hne heq => hne (by have := hgen _ _ heq; omega))
    have hsub : (List.range (taken.length + 1)).map (fun k => gen (n + k)) ⊆ taken := by
      intro x hx
      obtain ⟨k, hk, rfl⟩ := List.mem_map.1 hx
      exact h k (List.mem_range.1 hk)
    have := List.Nodup.length_le_of_subset hnd hsub
    simp at this
    omega

theorem register_fresh (gen : Nat → String) (hgen : ∀ a b, gen a = gen b → a = b)
    (a : Ast) (e : El) : register gen a e ∉ a.ids := by
  have hl : a.ids.length = a.nodes.length := by simp [Ast.ids]
  have hp := pick_fresh gen hgen a.ids a.nodes.length
  rw [hl] at hp
  unfold register
  split
  · split
    · rename_i h; exact h.2
    · exact hp
  · exact hp

/-! ## The forest -/

/-- What every walk keeps true. `ids` never repeat, every node is a root or the target
of one edge, and an edge's source sits before its target in registration order. -/
structure Forest (a : Ast) : Prop where
  nodup : a.ids.Nodup
  once : (a.roots ++ a.edges.map (·.target)).Perm a.ids
  ordered : ∀ e ∈ a.edges, ∃ i j : Nat, i < j ∧ a.ids[i]? = some e.source ∧ a.ids[j]? = some e.target

/-- Walking only appends nodes, so a registered id keeps its place. -/
def Extends (a b : Ast) : Prop := ∃ l, b.ids = a.ids ++ l

theorem Extends.refl (a : Ast) : Extends a a := ⟨[], by simp⟩

theorem Extends.trans {a b c : Ast} (h1 : Extends a b) (h2 : Extends b c) : Extends a c := by
  obtain ⟨l1, h1⟩ := h1; obtain ⟨l2, h2⟩ := h2
  exact ⟨l1 ++ l2, by rw [h2, h1, List.append_assoc]⟩

theorem getElem?_append_of {l : List String} (m : List String) {i : Nat} {x : String}
    (h : l[i]? = some x) : (l ++ m)[i]? = some x := by
  rw [List.getElem?_append_left (List.getElem?_eq_some_iff.1 h).1]
  exact h

theorem forest_add (gen : Nat → String) (hgen : ∀ a b, gen a = gen b → a = b) (a : Ast)
    (e : El) (parent : Option (String × String × Option String × Nat)) (h : Forest a)
    (hp : ∀ p ∈ parent, p.1 ∈ a.ids) :
    Forest (link (addNode a (register gen a e) e) (register gen a e) parent) ∧
      Extends a (link (addNode a (register gen a e) e) (register gen a e) parent) ∧
      register gen a e ∈ (link (addNode a (register gen a e) e) (register gen a e) parent).ids := by
  generalize hbid : register gen a e = bid
  have hfresh := register_fresh gen hgen a e
  rw [hbid] at hfresh
  have hids : (link (addNode a bid e) bid parent).ids = a.ids ++ [bid] := by
    cases parent <;> simp [link, addNode, Ast.ids]
  refine ⟨⟨?_, ?_, ?_⟩, ⟨[bid], hids⟩, by rw [hids]; simp⟩
  · rw [hids, List.nodup_append]
    refine ⟨h.nodup, by simp, ?_⟩
    intro x hx y hy hxy
    simp only [List.mem_singleton] at hy
    subst hy hxy
    exact hfresh hx
  · rw [hids]
    have := h.once
    cases parent with
    | none =>
      simp only [link, addNode]
      rw [List.append_assoc]
      refine (List.perm_append_comm.append_left a.roots).trans ?_
      rw [← List.append_assoc]
      exact this.append_right [bid]
    | some p =>
      obtain ⟨p, et, slot, ord⟩ := p
      simp only [link, addNode, List.map_append, List.map_cons, List.map_nil, ← List.append_assoc]
      exact this.append_right [bid]
  · intro ed hed
    rw [hids]
    cases parent with
    | none =>
      simp only [link, addNode] at hed
      obtain ⟨i, j, hij, hi, hj⟩ := h.ordered ed hed
      exact ⟨i, j, hij, getElem?_append_of _ hi, getElem?_append_of _ hj⟩
    | some p =>
      obtain ⟨p, et, slot, ord⟩ := p
      simp only [link, addNode, List.mem_append, List.mem_singleton] at hed
      rcases hed with hed | rfl
      · obtain ⟨i, j, hij, hi, hj⟩ := h.ordered ed hed
        exact ⟨i, j, hij, getElem?_append_of _ hi, getElem?_append_of _ hj⟩
      · obtain ⟨i, hi, hget⟩ := List.getElem_of_mem (hp _ rfl)
        exact ⟨i, a.ids.length, hi, getElem?_append_of _ (List.getElem?_eq_some_iff.2 ⟨hi, hget⟩),
          by simp⟩

mutual
theorem walkBlock_forest (gen : Nat → String) (hgen : ∀ a b, gen a = gen b → a = b) (a : Ast)
    (parent : Option (String × String × Option String × Nat)) (h : Forest a)
    (hp : ∀ p ∈ parent, p.1 ∈ a.ids) :
    ∀ e, Forest (walkBlock gen a parent e) ∧ Extends a (walkBlock gen a parent e)
  | .mk tag attrs text children => by
    obtain ⟨h1, h2, h3⟩ := forest_add gen hgen a (.mk tag attrs text children) parent h hp
    unfold walkBlock
    obtain ⟨r1, r2⟩ := walkContainers_forest gen hgen _ _ h1 h3 children
    exact ⟨r1, h2.trans r2⟩

theorem walkContainers_forest (gen : Nat → String) (hgen : ∀ a b, gen a = gen b → a = b) (a : Ast)
    (bid : String) (h : Forest a) (hb : bid ∈ a.ids) :
    ∀ cs, Forest (walkContainers gen a bid cs) ∧ Extends a (walkContainers gen a bid cs)
  | [] => ⟨h, Extends.refl a⟩
  | (.mk tag attrs text inner) :: cs => by
    rw [walkContainers]
    have step : Forest (if isContainer tag then walkNested gen a bid tag (slotOf (.mk tag attrs text inner)) 0 inner else a) ∧
        Extends a (if isContainer tag then walkNested gen a bid tag (slotOf (.mk tag attrs text inner)) 0 inner else a) := by
      split
      · exact walkNested_forest gen hgen a bid tag _ 0 h hb inner
      · exact ⟨h, Extends.refl a⟩
    obtain ⟨l, hl⟩ := step.2
    obtain ⟨r1, r2⟩ := walkContainers_forest gen hgen _ bid step.1 (by rw [hl]; simp [hb]) cs
    exact ⟨r1, step.2.trans r2⟩

theorem walkNested_forest (gen : Nat → String) (hgen : ∀ a b, gen a = gen b → a = b) (a : Ast)
    (bid tag : String) (slot : Option String) (i : Nat) (h : Forest a) (hb : bid ∈ a.ids) :
    ∀ bs, Forest (walkNested gen a bid tag slot i bs) ∧ Extends a (walkNested gen a bid tag slot i bs)
  | [] => ⟨h, Extends.refl a⟩
  | b :: bs => by
    rw [walkNested]
    split
    · obtain ⟨r1, r2⟩ := walkBlock_forest gen hgen a (some (bid, tag, slot, i)) h
        (by simpa using hb) b
      obtain ⟨l, hl⟩ := r2
      obtain ⟨s1, s2⟩ := walkNested_forest gen hgen _ bid tag slot (i + 1) r1
        (by rw [hl]; simp [hb]) bs
      exact ⟨s1, Extends.trans ⟨l, hl⟩ s2⟩
    · exact walkNested_forest gen hgen a bid tag slot i h hb bs
end

theorem forest_empty : Forest Ast.empty := ⟨by simp [Ast.empty, Ast.ids], by simp [Ast.empty, Ast.ids], by simp [Ast.empty]⟩

/-- **root_to_block_ast always builds a forest.** -/
theorem build_forest (gen : Nat → String) (hgen : ∀ a b, gen a = gen b → a = b) (root : El) :
    Forest (build gen root) := by
  unfold build
  generalize root.children = cs
  suffices ∀ (a : Ast), Forest a →
      Forest (cs.foldl (fun a c => if c.tag = "block" then walkBlock gen a none c else a) a) from
    this _ forest_empty
  induction cs with
  | nil => intro a h; exact h
  | cons c cs ih =>
    intro a h
    simp only [List.foldl_cons]
    apply ih
    split
    · exact (walkBlock_forest gen hgen a none h (by simp) c).1
    · exact h

/-- No chain of edges comes back to where it started: rank each node by when it was
registered, and every edge goes up in rank. -/
theorem build_acyclic (gen : Nat → String) (hgen : ∀ a b, gen a = gen b → a = b) (root : El) :
    ∃ rank : String → Nat, ∀ e ∈ (build gen root).edges, rank e.source < rank e.target := by
  have hf := build_forest gen hgen root
  refine ⟨fun x => (build gen root).ids.idxOf x, fun e he => ?_⟩
  obtain ⟨i, j, hij, hi, hj⟩ := hf.ordered e he
  obtain ⟨hi', hie⟩ := List.getElem?_eq_some_iff.1 hi
  obtain ⟨hj', hje⟩ := List.getElem?_eq_some_iff.1 hj
  show List.idxOf e.source _ < List.idxOf e.target _
  rw [← hie, ← hje, List.Nodup.idxOf_getElem hf.nodup, List.Nodup.idxOf_getElem hf.nodup]
  exact hij

/-! ## The Python's generated ids -/

def vexGen (n : Nat) : String := "generated_" ++ toString n

theorem vexGen_injective : ∀ a b, vexGen a = vexGen b → a = b := by
  intro a b h
  simp only [vexGen, String.append_right_inj, Nat.toString_eq_repr] at h
  exact Nat.repr_injective h

/-! ## The Python's stack walk -/

abbrev Parent := Option (String × String × Option String × Nat)

/-- The blocks of one container, as children_of lists them. -/
def nestedItems (bid tag : String) (slot : Option String) : Nat → List El → List (El × Parent)
  | _, [] => []
  | i, b :: bs =>
    if b.tag = "block" then (b, some (bid, tag, slot, i)) :: nestedItems bid tag slot (i + 1) bs
    else nestedItems bid tag slot i bs

/-- children_of: every block under the next/statement/value containers, in order. -/
def containerItems (bid : String) : List El → List (El × Parent)
  | [] => []
  | (.mk tag attrs text inner) :: cs =>
    (if isContainer tag then nestedItems bid tag (slotOf (.mk tag attrs text inner)) 0 inner else []) ++
      containerItems bid cs

def walkItems (gen : Nat → String) (a : Ast) (items : List (El × Parent)) : Ast :=
  items.foldl (fun a ep => walkBlock gen a ep.2 ep.1) a

mutual
def El.size : El → Nat
  | .mk _ _ _ cs => 1 + sizeList cs
def sizeList : List El → Nat
  | [] => 0
  | c :: cs => c.size + sizeList cs
end

def itemsSize (items : List (El × Parent)) : Nat := (items.map (·.1.size)).sum

/-- The while loop of root_to_block_ast: pop the top, register it, then push its
children so the first one is on top. Each pop costs one unit of fuel. -/
def stackRun (gen : Nat → String) : Nat → Ast → List (El × Parent) → Ast
  | 0, a, _ => a
  | _, a, [] => a
  | f + 1, a, (e, p) :: rest =>
    stackRun gen f (link (addNode a (register gen a e) e) (register gen a e) p)
      (containerItems (register gen a e) e.children ++ rest)

/-- root_to_block_ast as the Python runs it, with fuel for every block there is. -/
def stackBuild (gen : Nat → String) (root : El) : Ast :=
  let items := (root.children.filter (fun c => decide (c.tag = "block"))).map (·, (none : Parent))
  stackRun gen (itemsSize items) Ast.empty items

theorem walkNested_eq (gen : Nat → String) (bid tag : String) (slot : Option String) :
    ∀ (bs : List El) (a : Ast) (i : Nat),
      walkNested gen a bid tag slot i bs = walkItems gen a (nestedItems bid tag slot i bs)
  | [], a, i => by simp [walkNested, nestedItems, walkItems]
  | b :: bs, a, i => by
    rw [walkNested, nestedItems]
    split
    · rw [walkNested_eq gen bid tag slot bs]; simp [walkItems]
    · exact walkNested_eq gen bid tag slot bs a i

theorem walkContainers_eq (gen : Nat → String) (bid : String) :
    ∀ (cs : List El) (a : Ast), walkContainers gen a bid cs = walkItems gen a (containerItems bid cs)
  | [], a => by simp [walkContainers, containerItems, walkItems]
  | (.mk tag attrs text inner) :: cs, a => by
    rw [walkContainers, containerItems, walkContainers_eq gen bid cs]
    split
    · rw [walkNested_eq]; simp [walkItems]
    · simp [walkItems]

theorem walkBlock_eq (gen : Nat → String) (a : Ast) (p : Parent) (e : El) :
    walkBlock gen a p e =
      walkItems gen (link (addNode a (register gen a e) e) (register gen a e) p)
        (containerItems (register gen a e) e.children) := by
  cases e with
  | mk tag attrs text children =>
    rw [walkBlock, walkContainers_eq]
    rfl

theorem itemsSize_append (l m : List (El × Parent)) : itemsSize (l ++ m) = itemsSize l + itemsSize m := by
  simp [itemsSize]

theorem nestedItems_size (bid tag : String) (slot : Option String) :
    ∀ (bs : List El) (i : Nat), itemsSize (nestedItems bid tag slot i bs) ≤ sizeList bs
  | [], _ => by simp [nestedItems, itemsSize, sizeList]
  | b :: bs, i => by
    have := nestedItems_size bid tag slot bs
    rw [nestedItems, sizeList]
    split
    · have h := this (i + 1)
      simp only [itemsSize, List.map_cons, List.sum_cons] at h ⊢
      omega
    · have h := this i; omega

theorem containerItems_size (bid : String) :
    ∀ cs : List El, itemsSize (containerItems bid cs) ≤ sizeList cs
  | [] => by simp [containerItems, itemsSize, sizeList]
  | (.mk tag attrs text inner) :: cs => by
    have ih := containerItems_size bid cs
    rw [containerItems, itemsSize_append, sizeList, El.size]
    split
    · have := nestedItems_size bid tag (slotOf (.mk tag attrs text inner)) inner 0; omega
    · rw [show itemsSize ([] : List (El × Parent)) = 0 from rfl]; omega

theorem size_pos (e : El) : 1 ≤ e.size := by cases e; simp [El.size]

theorem stackRun_eq (gen : Nat → String) :
    ∀ (f : Nat) (a : Ast) (items : List (El × Parent)),
      itemsSize items ≤ f → stackRun gen f a items = walkItems gen a items
  | 0, a, [], _ => by simp [stackRun, walkItems]
  | 0, a, (e, p) :: rest, h => by
    have := size_pos e
    simp only [itemsSize, List.map_cons, List.sum_cons] at h
    omega
  | f + 1, a, [], _ => by simp [stackRun, walkItems]
  | f + 1, a, (e, p) :: rest, h => by
    rw [stackRun, stackRun_eq gen f]
    · simp only [walkItems, List.foldl_append, List.foldl_cons]
      rw [walkBlock_eq]
      rfl
    · rw [itemsSize_append]
      have h1 := containerItems_size (register gen a e) e.children
      have h2 : e.size = 1 + sizeList e.children := by cases e; simp [El.size, El.children]
      simp only [itemsSize, List.map_cons, List.sum_cons] at h h1 ⊢
      omega

theorem build_eq_walkItems (gen : Nat → String) :
    ∀ (cs : List El) (a : Ast),
      cs.foldl (fun a c => if c.tag = "block" then walkBlock gen a none c else a) a =
        walkItems gen a ((cs.filter (fun c => decide (c.tag = "block"))).map (·, (none : Parent)))
  | [], a => by simp [walkItems]
  | c :: cs, a => by
    simp only [List.foldl_cons, List.filter_cons]
    split
    · rename_i h
      simp only [h, decide_true]
      rw [build_eq_walkItems gen cs]
      simp [walkItems]
    · rename_i h
      simp only [h, decide_false]
      exact build_eq_walkItems gen cs a

/-- **The stack walk the Python runs builds exactly the recursive pre-order AST.** -/
theorem stackBuild_eq_build (gen : Nat → String) (root : El) : stackBuild gen root = build gen root := by
  unfold stackBuild build
  rw [stackRun_eq gen _ _ _ (Nat.le_refl _), build_eq_walkItems]

/-- **The AST the Python builds is a forest, with no assumption left.** -/
theorem vex_forest (root : El) : Forest (stackBuild vexGen root) := by
  rw [stackBuild_eq_build]; exact build_forest vexGen vexGen_injective root

theorem vex_acyclic (root : El) :
    ∃ rank : String → Nat, ∀ e ∈ (stackBuild vexGen root).edges, rank e.source < rank e.target := by
  rw [stackBuild_eq_build]; exact build_acyclic vexGen vexGen_injective root

end LearnerProofs.AstBuilder
