/-!
# Session segmentation (learner_models/episodes.py, SessionSegmenter)

`push` copies SessionSegmenter.push: rule 1 (inactive pause), rule 3 (post-run
pause), then rule 2 (extend or close the open episode). Event types are reduced to
the classes the Python tests them against, and times are whole seconds.
-/
namespace LearnerProofs.Segment

/-- code: CODE_EVENTS. playground: the transparent soft events. menu: the other soft
events. other: anything else. -/
inductive Ev where
  | code
  | runStart
  | runEnd
  | reset
  | playground
  | menu
  | other
  deriving DecidableEq, Repr

def Ev.soft : Ev → Bool
  | .playground | .menu => true
  | _ => false

def Ev.transparent : Ev → Bool
  | .playground => true
  | _ => false

inductive Kind where
  | code
  | run
  | reset
  deriving DecidableEq, Repr

def Ev.opens : Ev → Option Kind
  | .code => some .code
  | .runStart => some .run
  | .reset => some .reset
  | _ => none

structure Episode where
  kind : Kind
  start : Nat
  stop : Nat
  startTs : Option Int
  stopTs : Option Int
  soft : List Nat
  deriving DecidableEq, Repr

inductive PauseKind where
  | inactive
  | postRun
  deriving DecidableEq, Repr

structure Pause where
  after : Nat
  duration : Int
  kind : PauseKind
  deriving DecidableEq, Repr

structure Seg where
  count : Nat
  closed : List Episode
  cur : Option Episode
  inactive : List Pause
  postRun : List Pause
  awaiting : List (Nat × Option Int)
  prevTs : Option Int

def Seg.init : Seg := ⟨0, [], none, [], [], [], none⟩

def shortPause : Int := 5
def pauseThreshold : Int := 300
def pauseMax : Int := 86400

/-- The gap before event `i`, when both times are known. -/
def gapBefore (i : Nat) (prevTs ts : Option Int) : Option Int :=
  match prevTs, ts with
  | some p, some t => if 1 ≤ i then some (t - p) else none
  | _, _ => none

def isHard : Option Int → Bool
  | some g => decide (shortPause < g ∧ g ≤ pauseMax ∧ pauseThreshold ≤ g)
  | none => false

def postRunPause (ts : Option Int) : Nat × Option Int → Option Pause
  | (li, some l) =>
    match ts with
    | some t => if t - l ≤ shortPause ∨ pauseThreshold ≤ t - l then none else some ⟨li, t - l, .postRun⟩
    | none => none
  | (_, none) => none

def extend (ep : Episode) (i : Nat) (ts : Option Int) : Episode :=
  { ep with stop := i + 1, stopTs := ts }

/-- The tail of push: event `i` opens an episode if it is a CODE, RUN or RESET event. -/
def openNew (s : Seg) (e : Ev) (i : Nat) (ts : Option Int) : Seg :=
  match e.opens with
  | none => s
  | some k =>
    let ep : Episode := ⟨k, i, i + 1, ts, ts, []⟩
    if k = .reset then { s with closed := s.closed ++ [ep] } else { s with cur := some ep }

/-- Rule 2, on the state after rules 1 and 3. -/
def rule2 (s : Seg) (e : Ev) (i : Nat) (ts : Option Int) (hard : Bool) : Seg :=
  match s.cur with
  | none => openNew s e i ts
  | some ep =>
    let closeIt := { s with closed := s.closed ++ [ep], cur := none }
    if hard then openNew closeIt e i ts
    else if ep.kind = .run ∧ e = .runEnd then
      { s with closed := s.closed ++ [extend ep i ts], cur := none,
               awaiting := s.awaiting ++ [(i, ts)] }
    else if ep.kind ≠ .run ∧ e = .code then { s with cur := some (extend ep i ts) }
    else if e.soft then { s with cur := some { extend ep i ts with soft := ep.soft ++ [i] } }
    else openNew closeIt e i ts

def push (s : Seg) (e : Ev) (ts : Option Int) : Seg :=
  let i := s.count
  let gap := gapBefore i s.prevTs ts
  let hard := isHard gap
  let inactive := if hard then s.inactive ++ [⟨i - 1, gap.getD 0, .inactive⟩] else s.inactive
  let rule3 := !e.transparent && !s.awaiting.isEmpty
  let postRun := if rule3 then s.postRun ++ s.awaiting.filterMap (postRunPause ts) else s.postRun
  let awaiting := if rule3 then [] else s.awaiting
  let s' := { s with count := i + 1, prevTs := ts, inactive, postRun, awaiting }
  rule2 s' e i ts hard

def pushAll (s : Seg) : List (Ev × Option Int) → Seg
  | [] => s
  | (e, ts) :: rest => pushAll (push s e ts) rest

def Seg.episodes (s : Seg) : List Episode := s.closed ++ s.cur.toList

def Seg.pauses (s : Seg) : List Pause :=
  (s.inactive ++ s.postRun).mergeSort (fun a b => decide (a.after ≤ b.after))

/-- segment_session. -/
def segment (evs : List (Ev × Option Int)) : List Episode × List Pause :=
  let s := pushAll Seg.init evs
  (s.episodes, s.pauses)

/-! ## Invariants

The lemmas about `rule2` see only the state after rules 1 and 3, so each one splits
over a dozen cases instead of all of push. -/

theorem rule2_keeps (t : Seg) (e : Ev) (i : Nat) (ts : Option Int) (hard : Bool) :
    (rule2 t e i ts hard).count = t.count ∧ (rule2 t e i ts hard).inactive = t.inactive ∧
      (rule2 t e i ts hard).postRun = t.postRun := by
  simp only [rule2, openNew]
  repeat' split
  all_goals simp_all

theorem rule2_bounds (t : Seg) (e : Ev) (i : Nat) (ts : Option Int) (hard : Bool)
    (hc : ∀ x ∈ t.closed, x.start < x.stop ∧ x.stop ≤ i)
    (hu : ∀ x ∈ t.cur, x.start < x.stop ∧ x.stop = i) :
    (∀ x ∈ (rule2 t e i ts hard).closed, x.start < x.stop ∧ x.stop ≤ i + 1) ∧
    (∀ x ∈ (rule2 t e i ts hard).cur, x.start < x.stop ∧ x.stop = i + 1) := by
  have hc' : ∀ x ∈ t.closed, x.start < x.stop ∧ x.stop ≤ i + 1 :=
    fun x hx => ⟨(hc x hx).1, Nat.le_succ_of_le (hc x hx).2⟩
  simp only [rule2, openNew, extend]
  repeat' split
  all_goals simp_all [or_imp, forall_and]
  all_goals omega

theorem rule2_sorted (t : Seg) (e : Ev) (i : Nat) (ts : Option Int) (hard : Bool)
    (hs : t.closed.Pairwise (fun a b => a.stop ≤ b.start))
    (hc : ∀ x ∈ t.closed, x.stop ≤ i)
    (hu : ∀ x ∈ t.cur, x.start < x.stop ∧ x.stop = i)
    (ha : ∀ x ∈ t.cur, ∀ a ∈ t.closed, a.stop ≤ x.start) :
    (rule2 t e i ts hard).closed.Pairwise (fun a b => a.stop ≤ b.start) ∧
    (∀ x ∈ (rule2 t e i ts hard).cur, ∀ a ∈ (rule2 t e i ts hard).closed, a.stop ≤ x.start) := by
  simp only [rule2, openNew, extend]
  repeat' split
  all_goals simp_all [or_imp, forall_and, List.pairwise_append]



theorem rule2_pause (t : Seg) (e : Ev) (i : Nat) (ts : Option Int) (hard : Bool) (a : Nat)
    (hA : ∀ x ∈ t.closed, x.start ≤ a → x.stop ≤ a + 1)
    (hB : a + 1 ≤ i)
    (hC : ∀ x ∈ t.cur, x.stop = i ∧ (x.start ≤ a → hard = true ∧ a + 1 = i)) :
    (∀ x ∈ (rule2 t e i ts hard).closed, x.start ≤ a → x.stop ≤ a + 1) ∧
    (∀ x ∈ (rule2 t e i ts hard).cur, a < x.start) := by
  simp only [rule2, openNew, extend]
  repeat' split
  all_goals simp_all [or_imp, forall_and]
  all_goals omega


/-- Coverage, as a Bool so the cases need no witnesses. -/
def covers (l : List Episode) (j : Nat) : Bool := l.any (fun x => decide (x.start ≤ j ∧ j < x.stop))

@[simp] theorem covers_append (l m : List Episode) (j : Nat) :
    covers (l ++ m) j = (covers l j || covers m j) := by simp [covers, List.any_append]

@[simp] theorem covers_cons (x : Episode) (l : List Episode) (j : Nat) :
    covers (x :: l) j = (decide (x.start ≤ j ∧ j < x.stop) || covers l j) := by simp [covers]

@[simp] theorem covers_nil (j : Nat) : covers [] j = false := rfl

theorem rule2_covers (t : Seg) (e : Ev) (i : Nat) (ts : Option Int) (hard : Bool) (j : Nat)
    (hu : ∀ x ∈ t.cur, x.start < x.stop ∧ x.stop = i)
    (h : covers (t.closed ++ t.cur.toList) j = true ∨ (j = i ∧ e.opens.isSome)) :
    covers ((rule2 t e i ts hard).closed ++ (rule2 t e i ts hard).cur.toList) j = true := by
  simp only [rule2, openNew, extend]
  repeat' split
  all_goals simp_all
  all_goals (generalize covers t.closed j = c at *; cases c <;> simp_all [Ev.opens] <;> omega)


theorem push_eq (s : Seg) (e : Ev) (ts : Option Int) :
    push s e ts =
      rule2 { s with
          count := s.count + 1, prevTs := ts,
          inactive := if isHard (gapBefore s.count s.prevTs ts)
            then s.inactive ++ [⟨s.count - 1, (gapBefore s.count s.prevTs ts).getD 0, .inactive⟩]
            else s.inactive,
          postRun := if !e.transparent && !s.awaiting.isEmpty
            then s.postRun ++ s.awaiting.filterMap (postRunPause ts) else s.postRun,
          awaiting := if !e.transparent && !s.awaiting.isEmpty then [] else s.awaiting }
        e s.count ts (isHard (gapBefore s.count s.prevTs ts)) := rfl

theorem gap_pos {i : Nat} {p t : Option Int} (h : isHard (gapBefore i p t) = true) : 1 ≤ i := by
  simp only [gapBefore] at h
  split at h
  · split at h
    · assumption
    · simp [isHard] at h
  · simp [isHard] at h

theorem gap_bounds {i : Nat} {p t : Option Int} (h : isHard (gapBefore i p t) = true) :
    pauseThreshold ≤ (gapBefore i p t).getD 0 ∧ (gapBefore i p t).getD 0 ≤ pauseMax := by
  revert h
  unfold gapBefore
  split
  · split
    · intro h
      simp only [isHard, Option.getD_some, pauseThreshold, pauseMax, shortPause] at h ⊢
      have := of_decide_eq_true h
      omega
    · simp [isHard]
  · simp [isHard]

theorem postRunPause_mem {ts : Option Int} {l : List (Nat × Option Int)} {q : Pause}
    (h : q ∈ l.filterMap (postRunPause ts)) :
    q.kind = .postRun ∧ shortPause < q.duration ∧ q.duration < pauseThreshold := by
  obtain ⟨a, -, ha⟩ := List.mem_filterMap.1 h
  revert ha
  simp only [postRunPause]
  split
  · split
    · split
      · simp
      · rename_i hc
        intro ha; injection ha with ha; subst ha
        simp only [shortPause, pauseThreshold] at *
        refine ⟨?_, ?_, ?_⟩ <;> first | trivial | rfl | omega
    · simp
  · simp

/-- What holds after every push. -/
structure Inv (s : Seg) : Prop where
  closed_bounds : ∀ x ∈ s.closed, x.start < x.stop ∧ x.stop ≤ s.count
  closed_sorted : s.closed.Pairwise (fun a b => a.stop ≤ b.start)
  cur_bounds : ∀ x ∈ s.cur, x.start < x.stop ∧ x.stop = s.count
  cur_after : ∀ x ∈ s.cur, ∀ a ∈ s.closed, a.stop ≤ x.start
  pause_before : ∀ p ∈ s.inactive, p.after + 2 ≤ s.count
  pause_closed : ∀ p ∈ s.inactive, ∀ x ∈ s.closed, x.start ≤ p.after → x.stop ≤ p.after + 1
  pause_cur : ∀ p ∈ s.inactive, ∀ x ∈ s.cur, p.after < x.start
  inactive_kind : ∀ p ∈ s.inactive,
    p.kind = .inactive ∧ pauseThreshold ≤ p.duration ∧ p.duration ≤ pauseMax
  post_kind : ∀ p ∈ s.postRun,
    p.kind = .postRun ∧ shortPause < p.duration ∧ p.duration < pauseThreshold

theorem inv_init : Inv Seg.init := by
  constructor <;> simp [Seg.init]

theorem inv_push (s : Seg) (e : Ev) (ts : Option Int) (h : Inv s) : Inv (push s e ts) := by
  rw [push_eq]
  generalize hh : isHard (gapBefore s.count s.prevTs ts) = hard
  have hg : hard = true → 1 ≤ s.count := fun h1 => gap_pos (hh ▸ h1)
  have hgb : hard = true → pauseThreshold ≤ (gapBefore s.count s.prevTs ts).getD 0 ∧
      (gapBefore s.count s.prevTs ts).getD 0 ≤ pauseMax := fun h1 => gap_bounds (hh ▸ h1)
  generalize (gapBefore s.count s.prevTs ts).getD 0 = g at hgb
  obtain ⟨hcb, hcs, hub, hua, hpb, hpc, hpu, hik, hpk⟩ := h
  have hcb' : ∀ x ∈ s.closed, x.stop ≤ s.count := fun x hx => (hcb x hx).2
  have keeps := rule2_keeps
  -- the state rule2 starts from
  generalize ht : ({ s with
      count := s.count + 1, prevTs := ts,
      inactive := if hard then s.inactive ++ [⟨s.count - 1, g, .inactive⟩] else s.inactive,
      postRun := if !e.transparent && !s.awaiting.isEmpty
        then s.postRun ++ s.awaiting.filterMap (postRunPause ts) else s.postRun,
      awaiting := if !e.transparent && !s.awaiting.isEmpty then [] else s.awaiting } : Seg) = t
  have tc : t.closed = s.closed := by rw [← ht]
  have tu : t.cur = s.cur := by rw [← ht]
  have tn : t.count = s.count + 1 := by rw [← ht]
  have ti : t.inactive = if hard then s.inactive ++ [⟨s.count - 1, g, .inactive⟩] else s.inactive := by
    rw [← ht]
  have tp : ∀ p ∈ t.postRun,
      p.kind = .postRun ∧ shortPause < p.duration ∧ p.duration < pauseThreshold := by
    rw [← ht]
    intro p hp
    simp only at hp
    split at hp
    · rcases List.mem_append.1 hp with hp | hp
      · exact hpk p hp
      · exact postRunPause_mem hp
    · exact hpk p hp
  have bounds := rule2_bounds t e s.count ts hard (by rw [tc]; exact hcb) (by rw [tu]; exact hub)
  have sorted := rule2_sorted t e s.count ts hard (by rw [tc]; exact hcs) (by rw [tc]; exact hcb')
    (by rw [tu]; exact hub) (by rw [tu, tc]; exact hua)
  -- every inactive pause, old or new, meets rule2_pause's conditions
  have old : ∀ q ∈ s.inactive, q.after + 2 ≤ s.count + 1 ∧
      (∀ x ∈ (rule2 t e s.count ts hard).closed, x.start ≤ q.after → x.stop ≤ q.after + 1) ∧
      (∀ x ∈ (rule2 t e s.count ts hard).cur, q.after < x.start) ∧
      (q.kind = .inactive ∧ pauseThreshold ≤ q.duration ∧ q.duration ≤ pauseMax) := by
    intro q hq
    have rp := rule2_pause t e s.count ts hard q.after (by rw [tc]; exact hpc q hq)
      (by have := hpb q hq; omega)
      (by rw [tu]; intro x hx; refine ⟨(hub x hx).2, fun h1 => ?_⟩
          have := hpu q hq x hx; omega)
    exact ⟨Nat.le_succ_of_le (hpb q hq), rp.1, rp.2, hik q hq⟩
  have pauses : ∀ p ∈ t.inactive, p.after + 2 ≤ s.count + 1 ∧
      (∀ x ∈ (rule2 t e s.count ts hard).closed, x.start ≤ p.after → x.stop ≤ p.after + 1) ∧
      (∀ x ∈ (rule2 t e s.count ts hard).cur, p.after < x.start) ∧
      (p.kind = .inactive ∧ pauseThreshold ≤ p.duration ∧ p.duration ≤ pauseMax) := by
    intro p hp
    rw [ti] at hp
    split at hp
    · rename_i hhard
      rcases List.mem_append.1 hp with hp | hp
      · exact old p hp
      · simp only [List.mem_singleton] at hp
        subst hp
        have h1 := hg hhard
        have rp := rule2_pause t e s.count ts hard (s.count - 1)
          (by rw [tc]; intro x hx _; have := hcb' x hx; omega) (by omega)
          (by rw [tu]; intro x hx; exact ⟨(hub x hx).2, fun _ => ⟨hhard, by omega⟩⟩)
        exact ⟨by simp; omega, rp.1, rp.2, rfl, hgb hhard⟩
    · exact old p hp
  obtain ⟨kc, ki, kp⟩ := keeps t e s.count ts hard
  constructor
  · rw [kc, tn]; exact bounds.1
  · exact sorted.1
  · rw [kc, tn]; exact bounds.2
  · exact sorted.2
  · rw [ki, kc, tn]; intro p hp; exact (pauses p hp).1
  · rw [ki]; intro p hp; exact (pauses p hp).2.1
  · rw [ki]; intro p hp; exact (pauses p hp).2.2.1
  · rw [ki]; intro p hp; exact (pauses p hp).2.2.2
  · rw [kp]; exact tp

theorem count_push (s : Seg) (e : Ev) (ts : Option Int) : (push s e ts).count = s.count + 1 := by
  rw [push_eq, (rule2_keeps ..).1]

theorem inv_pushAll : ∀ (evs : List (Ev × Option Int)) (s : Seg), Inv s → Inv (pushAll s evs)
  | [], _, h => h
  | (e, ts) :: rest, s, h => inv_pushAll rest (push s e ts) (inv_push s e ts h)

theorem count_pushAll : ∀ (evs : List (Ev × Option Int)) (s : Seg),
    (pushAll s evs).count = s.count + evs.length
  | [], _ => rfl
  | (e, ts) :: rest, s => by
    rw [pushAll, count_pushAll rest, count_push, List.length_cons]; omega

/-- Every CODE, RUN or RESET event among `pre` lies in an episode. -/
def Covered (s : Seg) (pre : List (Ev × Option Int)) : Prop :=
  ∀ j (hj : j < pre.length), (pre[j].1.opens.isSome = true) →
    covers (s.closed ++ s.cur.toList) j = true

theorem covered_push (s : Seg) (pre : List (Ev × Option Int)) (e : Ev) (ts : Option Int)
    (hinv : Inv s) (hn : s.count = pre.length) (hc : Covered s pre) :
    Covered (push s e ts) (pre ++ [(e, ts)]) := by
  intro j hj ho
  rw [push_eq]
  apply rule2_covers
  · exact fun x hx => by have := hinv.cur_bounds x hx; omega
  · rw [List.length_append, List.length_singleton] at hj
    rcases Nat.lt_or_ge j pre.length with hlt | hge
    · rw [List.getElem_append_left hlt] at ho
      exact Or.inl (hc j hlt ho)
    · have : j = pre.length := by omega
      subst this
      simp only [List.getElem_concat_length] at ho
      exact Or.inr ⟨hn.symm, ho⟩

theorem covered_pushAll : ∀ (evs pre : List (Ev × Option Int)) (s : Seg),
    Inv s → s.count = pre.length → Covered s pre → Covered (pushAll s evs) (pre ++ evs)
  | [], pre, s, _, _, hc => by simpa [pushAll] using hc
  | (e, ts) :: rest, pre, s, hinv, hn, hc => by
    have := covered_pushAll rest (pre ++ [(e, ts)]) (push s e ts) (inv_push s e ts hinv)
      (by rw [count_push, hn, List.length_append, List.length_singleton])
      (covered_push s pre e ts hinv hn hc)
    simpa [pushAll] using this

/-! ## What segment_session returns -/

theorem segment_inv (evs : List (Ev × Option Int)) : Inv (pushAll Seg.init evs) :=
  inv_pushAll evs _ inv_init

/-- **Episodes are non-empty, in order, never overlap, and stay inside the session.** -/
theorem episodes_ordered (evs : List (Ev × Option Int)) :
    (segment evs).1.Pairwise (fun a b => a.stop ≤ b.start) ∧
    ∀ x ∈ (segment evs).1, x.start < x.stop ∧ x.stop ≤ evs.length := by
  have h := segment_inv evs
  have hn : (pushAll Seg.init evs).count = evs.length := by
    rw [count_pushAll]; exact Nat.zero_add _
  simp only [segment, Seg.episodes]
  constructor
  · rw [List.pairwise_append]
    refine ⟨h.closed_sorted, by
      cases hc : (pushAll Seg.init evs).cur <;> simp, ?_⟩
    intro a ha b hb
    cases hc : (pushAll Seg.init evs).cur with
    | none => simp [hc] at hb
    | some x =>
      simp [hc] at hb; subst hb
      exact h.cur_after _ hc a ha
  · intro x hx
    rcases List.mem_append.1 hx with hx | hx
    · have := h.closed_bounds x hx; omega
    · cases hc : (pushAll Seg.init evs).cur with
      | none => simp [hc] at hx
      | some y =>
        simp [hc] at hx; subst hx
        have := h.cur_bounds _ hc; omega

theorem mem_pauses {s : Seg} {p : Pause} : p ∈ s.pauses ↔ p ∈ s.inactive ∨ p ∈ s.postRun := by
  simp [Seg.pauses, List.mem_mergeSort]

/-- **No episode runs across an INACTIVE_PAUSE.** An episode that starts at or before
the event the pause follows ends with that event. -/
theorem no_episode_spans_inactive_pause (evs : List (Ev × Option Int)) :
    ∀ p ∈ (segment evs).2, p.kind = .inactive →
      ∀ x ∈ (segment evs).1, x.start ≤ p.after → x.stop ≤ p.after + 1 := by
  have h := segment_inv evs
  intro p hp hk x hx hs
  simp only [segment] at hp hx
  rcases mem_pauses.1 hp with hp | hp
  · simp only [Seg.episodes] at hx
    rcases List.mem_append.1 hx with hx | hx
    · exact h.pause_closed p hp x hx hs
    · have := h.pause_cur p hp x (by simpa using hx); omega
  · have := (h.post_kind p hp).1; rw [hk] at this; contradiction

/-- **Pause lengths**: an INACTIVE_PAUSE lasts PAUSE_THRESHOLD_S to PAUSE_MAX_S, a
POST_RUN_PAUSE more than SHORT_PAUSE_MIN_S and less than PAUSE_THRESHOLD_S. -/
theorem pause_durations (evs : List (Ev × Option Int)) :
    ∀ p ∈ (segment evs).2,
      (p.kind = .inactive ∧ pauseThreshold ≤ p.duration ∧ p.duration ≤ pauseMax) ∨
      (p.kind = .postRun ∧ shortPause < p.duration ∧ p.duration < pauseThreshold) := by
  have h := segment_inv evs
  intro p hp
  simp only [segment] at hp
  rcases mem_pauses.1 hp with hp | hp
  · exact Or.inl (h.inactive_kind p hp)
  · exact Or.inr (h.post_kind p hp)

/-- **Every CODE, RUN or RESET event lands in an episode.** -/
theorem opening_events_covered (evs : List (Ev × Option Int)) (j : Nat) (hj : j < evs.length)
    (ho : evs[j].1.opens.isSome = true) :
    ∃ x ∈ (segment evs).1, x.start ≤ j ∧ j < x.stop := by
  have := covered_pushAll evs [] Seg.init inv_init rfl (fun j hj => absurd hj (by simp))
    j (by simpa using hj) (by simpa using ho)
  simp [segment, Seg.episodes, covers, List.any_eq_true] at this ⊢
  rcases this with ⟨x, hx, h1, h2⟩ | ⟨x, hx, h1, h2⟩
  · exact ⟨x, Or.inl hx, h1, h2⟩
  · exact ⟨x, Or.inr hx, h1, h2⟩

end LearnerProofs.Segment
