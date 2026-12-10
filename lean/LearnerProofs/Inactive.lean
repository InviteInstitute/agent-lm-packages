/-!
# The inactive trigger (learner_models/triggers.py, detect_inactive_trigger)

Times are whole seconds. `detect` returns the run index of the fire that is due, or
`none`. The idle-minutes text is left out: the cross-check in test_lean_model.py
compares it.

The README's seam: the host reads the last event time and the last inactive fire
ever stored (closed rows included), persists each fire under
UNIQUE(student, session, type, run_index), and passes it back next poll. `poll` is
that host, and `poll_indices_distinct` proves the constraint never rejects a fire.
-/
namespace LearnerProofs.Inactive

def inactiveSeconds : Int := 240
def reAlertSeconds : Int := 600

def detect (last : Option Int) (now : Int) (lastFire : Option (Int × Int)) : Option Int :=
  match last with
  | none => none
  | some t =>
    if now - t < inactiveSeconds then none
    else match lastFire with
      | none => some (-1)
      | some (idx, firedAt) =>
        if ¬ firedAt < t ∧ now - firedAt < reAlertSeconds then none else some (idx - 1)

theorem no_events_no_fire (now : Int) (lf : Option (Int × Int)) : detect none now lf = none := rfl

/-- A fire needs INACTIVE_TRIGGER_SECONDS of idle time. -/
theorem fire_needs_idle {t now : Int} {lf j} (h : detect (some t) now lf = some j) :
    t + inactiveSeconds ≤ now := by
  simp only [detect] at h
  split at h
  · contradiction
  · omega

theorem first_fire {t now : Int} (h : t + inactiveSeconds ≤ now) :
    detect (some t) now none = some (-1) := by
  simp only [detect, inactiveSeconds] at *
  simp [show ¬ now - t < 240 by omega]

/-- Every re-alert steps the index down by one. -/
theorem index_steps_down {t now i a j : Int} (h : detect (some t) now (some (i, a)) = some j) :
    j = i - 1 := by
  simp only [detect] at h
  split at h
  · contradiction
  · split at h
    · contradiction
    · injection h with h; omega

/-- Within one idle streak (no event since the last fire), a re-alert waits
RE_ALERT_SECONDS. -/
theorem realert_waits {t now i a j : Int} (hsame : t ≤ a)
    (h : detect (some t) now (some (i, a)) = some j) : a + reAlertSeconds ≤ now := by
  simp only [detect] at h
  split at h
  · contradiction
  · split at h
    · contradiction
    · rename_i h2
      omega

/-- A new idle streak (the student acted after the last fire) fires as soon as it is
long enough, without waiting for the re-alert. -/
theorem new_streak_fires {t now i a : Int} (hnew : a < t) (h : t + inactiveSeconds ≤ now) :
    detect (some t) now (some (i, a)) = some (i - 1) := by
  simp only [detect, inactiveSeconds] at *
  simp [show ¬ now - t < 240 by omega, hnew]

/-! ## The host -/

/-- Polls of (last event time, now). Each fire is stored and handed back. -/
def poll : Option (Int × Int) → List (Int × Int) → List (Int × Int)
  | _, [] => []
  | lf, (t, now) :: ps =>
    match detect (some t) now lf with
    | some j => (j, now) :: poll (some (j, now)) ps
    | none => poll lf ps

def bound : Option (Int × Int) → Int
  | none => 0
  | some (i, _) => i

theorem detect_lt_bound {t now j : Int} {lf : Option (Int × Int)}
    (h : detect (some t) now lf = some j) : j < bound lf := by
  match lf with
  | none =>
    simp only [detect] at h
    split at h
    · contradiction
    · injection h with h; subst h; decide
  | some (i, a) =>
    rw [index_steps_down h]; simp only [bound]; omega

theorem poll_lt : ∀ (ps : List (Int × Int)) (lf : Option (Int × Int)),
    ∀ x ∈ poll lf ps, x.1 < bound lf
  | [], _ => by simp [poll]
  | (t, now) :: ps, lf => by
    intro x hx
    simp only [poll] at hx
    split at hx
    · rename_i j hj
      rcases List.mem_cons.1 hx with rfl | hx
      · exact detect_lt_bound hj
      · exact Int.lt_trans (poll_lt ps (some (j, now)) x hx) (detect_lt_bound hj)
    · exact poll_lt ps lf x hx

theorem poll_sorted : ∀ (ps : List (Int × Int)) (lf : Option (Int × Int)),
    (poll lf ps).Pairwise (fun x y => y.1 < x.1)
  | [], _ => by simp [poll]
  | (t, now) :: ps, lf => by
    simp only [poll]
    split
    · rename_i j _
      exact List.Pairwise.cons (fun y hy => poll_lt ps (some (j, now)) y hy) (poll_sorted ps _)
    · exact poll_sorted ps lf

/-- **Every stored fire gets its own run index**, all of them -1 or below, so the
UNIQUE constraint never drops a fire and never meets a real run's index. -/
theorem poll_indices_distinct (ps : List (Int × Int)) :
    ((poll none ps).map Prod.fst).Nodup ∧ ∀ x ∈ poll none ps, x.1 ≤ -1 := by
  refine ⟨?_, fun x hx => by have := poll_lt ps none x hx; simp only [bound] at this; omega⟩
  rw [List.Nodup, List.pairwise_map]
  exact (poll_sorted ps none).imp (fun h => by omega)

end LearnerProofs.Inactive
