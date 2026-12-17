"""All five intervention triggers in one place.

Four are momentary. They read the per-run edit distances. The Day 1 variant
also reads the measured weight cleared on each run.

  wheel_spin : >= WHEEL_SPIN_ZERO_RUNS zero-edit runs in a row (the student keeps
               running the same code), goes quiet until a real edit re-arms it.
  resilience : a real edit right after >= RESILIENCE_ZERO_RUNS zeros (they got unstuck).
  explorer   : one run with edit_distance >= EXPLORER_EDIT_DISTANCE (a big rewrite).
  iterative  : ITERATIVE_DEFAULT_THRESHOLD runs with edit_distance > 0 (steady editing).

The fifth, inactive, is the odd one out: it's about time, not edit distance, and it's
stateful (fire, re-alert, resolve over time). The decision is kept pure and its two
database touch-points are left to the caller. See the "inactive" section near the bottom
and the README for the full seam.
"""
from datetime import datetime, timezone
from math import isfinite

from .constants import (
    DAY1_GOAL_KG,
    EXPLORER_EDIT_DISTANCE,
    INACTIVE_TRIGGER_SECONDS,
    ITERATIVE_DEFAULT_THRESHOLD,
    ITERATIVE_EDIT_MIN,
    ITERATIVE_THRESHOLDS,
    RE_ALERT_SECONDS,
    RESILIENCE_ZERO_RUNS,
    WHEEL_SPIN_THRESHOLDS,
)
from .constants import (
    TRIGGER_LABELS as LABELS,
)


# ---------------------------------------------------------------------------
# The four momentary triggers
# ---------------------------------------------------------------------------
def detect_run_triggers(edit_distances, iterative_threshold=ITERATIVE_DEFAULT_THRESHOLD, *,
                        wheel_spin="wheel_spin", weights_kg=None):
    """One pass over the edit_distance sequence (its first element is None). Returns
    a (trigger_type, run_index, detail) tuple for each fire. It's deterministic,
    so callers can re-run it and dedupe on run_index instead of worrying about
    firing the same thing twice.

    Select wheel_spin, wheel_spin-day1 or wheel_spin-dayg. For Day 1 supply
    weights_kg in run order, including the initial run. Use None for missing data.

      wheel_spin : fires once per streak of unchanged reruns.
      resilience : a non-zero edit right after >= RESILIENCE_ZERO_RUNS zeros.
      explorer   : one run with edit_distance >= EXPLORER_EDIT_DISTANCE.
      iterative  : the running count of edits (> ITERATIVE_EDIT_MIN) hits the
                    threshold. A zero-edit run resets the count.
    """
    if wheel_spin == "wheel_spin-day1":
        if weights_kg is None:
            raise ValueError("wheel_spin-day1 requires weights_kg in run order")
        runs = ({"edit_distance": ed, "weight_cleared": kg}
                for ed, kg in zip(edit_distances, weights_kg, strict=True))
    else:
        runs = ({"edit_distance": ed} for ed in edit_distances)
    return _detect_run_triggers(runs, wheel_spin, iterative_threshold)


def detect_run_triggers_by_playground(runs, *, wheel_spin="wheel_spin"):
    """The primary entry point. Breaks `runs` into runs of the same
    playground and checks each stretch on its own, using that
    playground's iterative threshold (ITERATIVE_THRESHOLDS, falling back to the
    default). `runs` is what compute_run_edit_distances returned. Returns
    [(trigger_type, global_run_index, detail)].

    For wheel_spin-day1, attach each measured weight_cleared in kg to its run.
    Reaching the goal lasts for that playground throughout this call.
    wheel_spin-dayg and the default wheel_spin ignore weights.

    Streaks reset on a playground switch. Run indices stay global."""
    return _detect_run_triggers(runs, wheel_spin)


def _detect_run_triggers(runs, wheel_spin, iterative_threshold=None):
    if wheel_spin not in WHEEL_SPIN_THRESHOLDS:
        raise ValueError(f"Unknown wheel-spin detector: {wheel_spin!r}")
    wheel_threshold = WHEEL_SPIN_THRESHOLDS[wheel_spin]
    goals_met = set()
    prev_pg = None
    out = []
    for i, run in enumerate(runs):
        pg = run.get("playground")
        if i == 0 or pg != prev_pg:
            prev_pg = pg
            zero_streak = iter_count = 0
            wheel_armed = iter_armed = True
            threshold = iterative_threshold
            if threshold is None:
                threshold = ITERATIVE_THRESHOLDS.get(pg, ITERATIVE_DEFAULT_THRESHOLD)

        # The first run can meet the goal even though it has no edit distance.
        eligible = True
        if wheel_spin == "wheel_spin-day1":
            kg = run.get("weight_cleared")
            measured = type(kg) is int or (type(kg) is float and isfinite(kg))
            if measured and kg >= DAY1_GOAL_KG:
                goals_met.add(pg)
            eligible = measured and kg >= 0 and pg not in goals_met

        ed = run["edit_distance"]
        if ed is None:
            continue
        if ed > 0 and zero_streak >= RESILIENCE_ZERO_RUNS:
            out.append(("resilience", i, {"label": LABELS["resilience"],
                                          "value": f"recovered after {zero_streak} reruns"}))
        if ed == 0:
            zero_streak += 1
            if zero_streak >= wheel_threshold and wheel_armed and eligible:
                out.append((wheel_spin, i, {"label": LABELS[wheel_spin],
                                            "value": f"{zero_streak} identical reruns"}))
                wheel_armed = False
        else:
            zero_streak = 0
            wheel_armed = True
        if ed >= EXPLORER_EDIT_DISTANCE:
            out.append(("explorer", i, {"label": LABELS["explorer"], "value": f"changed {ed}"}))
        if ed > ITERATIVE_EDIT_MIN:
            iter_count += 1
            if iter_count >= threshold and iter_armed:
                out.append(("iterative", i, {"label": LABELS["iterative"],
                                             "value": f"{iter_count} steady edits"}))
                iter_armed = False
        if ed == 0:
            iter_count = 0
            iter_armed = True
    return out


# ---------------------------------------------------------------------------
# The fifth trigger: inactive (time-based, stateful, DB left to the caller)
# ---------------------------------------------------------------------------
# The two spots where inactive would normally hit a database (reading the last event
# time and the last time it fired, then writing the new fire) are pulled out into
# arguments and the return value, so no DB is imported here. Whoever integrates
# this wires those two spots up. There's a full write-up in the README's "inactive DB
# seam" section.

# Sentinel run_index for the first inactive fire (each re-alert decrements it).
INACTIVE_RUN_INDEX = -1


def is_inactive(last_event_ts, now):
    """True if the last event is older than the idle threshold. If last_event_ts is
    None (no events yet), never considered inactive."""
    if last_event_ts is None:
        return False
    return (now - last_event_ts).total_seconds() >= INACTIVE_TRIGGER_SECONDS


def detect_inactive_trigger(last_event_ts, now=None, last_inactive_fire=None):
    """Determine whether an inactive fire is due right now. Pure, no DB.

    Args:
      last_event_ts:      when the session's most recent event happened (aware UTC),
                          or None. Read this from wherever events are stored.
      now:                current time (aware UTC), defaults to utcnow.
      last_inactive_fire: the last inactive fire for this session as
                          (run_index, fired_at), or None if it's never fired. Read
                          this from wherever triggers are stored.

    Returns a (trigger_type, run_index, detail) tuple when something's due, otherwise
    None. When it fires, persist it (dedupe on run_index). When it comes back None
    because the student is active again, that's the cue to close out any open inactive
    row so the next idle streak starts clean.

    How it behaves: it fires once a session has been idle longer than
    INACTIVE_TRIGGER_SECONDS. The first fire gets INACTIVE_RUN_INDEX (-1). If the student
    is STILL idle RE_ALERT_SECONDS later, it fires again with the next index down, so a
    UNIQUE (student, session, type, run_index) constraint dedupes fires while still
    letting the re-alerts through. That way a student who never comes back keeps
    resurfacing instead of getting flagged once and forgotten.
    """
    now = now or datetime.now(timezone.utc)
    if not is_inactive(last_event_ts, now):
        return None  # active, so nothing to fire (closing the old row is on the caller)

    if last_inactive_fire is None:
        run_index = INACTIVE_RUN_INDEX  # first fire
    else:
        last_run_index, last_fired_at = last_inactive_fire
        # The student acted after that fire, so this is a new idle streak and is
        # due now, not RE_ALERT_SECONDS after the old one (a host polling slower
        # than the student came back never saw them active to close it).
        new_streak = last_event_ts > last_fired_at
        if not new_streak and (now - last_fired_at).total_seconds() < RE_ALERT_SECONDS:
            return None  # already fired recently, not time to re-alert yet
        run_index = last_run_index - 1  # step the index down, still unique

    idle_minutes = int((now - last_event_ts).total_seconds() // 60)
    return ("inactive", run_index,
            {"label": LABELS["inactive"], "value": f"idle {idle_minutes}m"})
