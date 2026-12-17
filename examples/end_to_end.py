"""
End-to-end walkthrough: one VEX student event stream -> everything the packages produce.

Run it (from the repo root, after `pip install .`):

    python examples/end_to_end.py

It builds a small synthetic session and shows, in order:
  1. log_parser_delta_engine, the current workspace as a compact LLM-ready prompt
  2. log_parser_delta_engine.generate_readable_text, the workspace as readable pseudo-code
  3. learner_models.compute_run_edit_distances, per-run code-change magnitude
  4. learner_models.detect_run_triggers_by_playground, the 4 momentary triggers
  5. learner_models.segment_session, the session split into episodes + pauses
  6. learner_models.detect_inactive_trigger, the 5th (sustained) trigger, DB-free
  7. goal_strategy.goal_profiles_from_events, goal evidence joined by run index

Everything below is plain data in, plain data out, no DB, no framework.
"""
from datetime import datetime, timedelta, timezone

import sys, os
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from log_parser_delta_engine import (
    generate_compact_prompt, generate_readable_text,
)
from learner_models import (
    compute_run_edit_distances, detect_run_triggers_by_playground,
    segment_session, detect_inactive_trigger,
)

# A tiny "program": a hat block driving forward. This is the VEX workspace XML
# that a VEX log carries inside content.project.workspace.
WORKSPACE = (
    '<xml>'
    '  <block type="pg_events_when_started" id="hat">'
    '    <next><block type="pg_drivetrain_drive_for" id="drive">'
    '      <field name="DIRECTION">fwd</field><field name="UNITS">mm</field>'
    '      <value name="AMOUNT"><shadow type="math_number"><field name="NUM">200</field></shadow></value>'
    '    </block></next>'
    '  </block>'
    '</xml>'
)


def make_run(ts, workspace=WORKSPACE, playground="RoverRescue"):
    """One runProject event in the shape both learner_models entry points read."""
    return {
        "event_type": "runProject",
        "ts": ts,
        "content": {"eventType": "runProject", "playground": playground,
                    "project": {"workspace": workspace}},
    }


# A session: the student runs the SAME code 7 times (wheel-spinning), with a short
# pause before the last run. Timestamps are epoch seconds, one minute apart.
t0 = 1_690_000_000.0
events = [make_run(t0 + i * 60) for i in range(6)]
events.append(make_run(t0 + 6 * 60 + 400))   # +400s gap -> an INACTIVE_PAUSE episode

BAR = "=" * 72


def main():
    # 1. Current workspace as a compact LLM prompt.
    print(BAR)
    print("1. log_parser_delta_engine, current workspace prompt")
    print(BAR)
    print(generate_compact_prompt(WORKSPACE))

    # 2. Same workspace, humanized to pseudo-code.
    print("\n" + BAR)
    print("2. generate_readable_text, readable pseudo-code")
    print(BAR)
    print(generate_readable_text(WORKSPACE))

    # 3. Per-run edit distances. Identical reruns -> 0, first run has no predecessor.
    print("\n" + BAR)
    print("3. compute_run_edit_distances, magnitude per run")
    print(BAR)
    runs = compute_run_edit_distances(events)["runs"]
    for r in runs:
        print(f"  run {r['index']}: edit_distance={r['edit_distance']}  playground={r['playground']}")

    # 4. Momentary triggers. Day G fires once on the third unchanged rerun.
    print("\n" + BAR)
    print("4. detect_run_triggers_by_playground, momentary triggers")
    print(BAR)
    fires = detect_run_triggers_by_playground(runs, wheel_spin="wheel_spin-dayg")
    if fires:
        for ttype, idx, detail in fires:
            print(f"  {ttype:12} @ run {idx}: {detail['label']}, {detail['value']}")
    else:
        print("  (none fired)")

    # 5. Episodes + pauses. segment_session reads only event_type + ts.
    print("\n" + BAR)
    print("5. segment_session, episodes + pauses")
    print(BAR)
    episodes, pauses = segment_session(events)
    pause_summary = [(p.get("episode_type"), round(p.get("duration", 0))) for p in pauses]
    print(f"  {len(episodes)} episodes: {[e.get('episode_type') for e in episodes]}")
    print(f"  {len(pauses)} pauses:   {pause_summary}   (episode_type, duration_s)")

    # 6. The sustained inactive trigger, pure: the caller passes in the two facts it needs.
    print("\n" + BAR)
    print("6. detect_inactive_trigger, the 5th trigger (DB-free)")
    print(BAR)
    now = datetime.now(timezone.utc)
    last_event = now - timedelta(minutes=10)      # student idle 10 min
    fire = detect_inactive_trigger(last_event, now=now, last_inactive_fire=None)
    print(f"  first fire: {fire}")
    print(f"  just fired again? {detect_inactive_trigger(last_event, now=now, last_inactive_fire=(-1, now))}"
          "  (None, not due for re-alert yet)")

    assert [(t, i) for t, i, _ in fires] == [("wheel_spin-dayg", 3)]
    assert fire and fire[0] == "inactive"
    from goal_strategy import goal_profiles_from_events
    goal_events = [make_run(t0, playground="CastleCrasherPlus"),
                   make_run(t0 + 60, playground="RoverRescue"),
                   make_run(t0 + 120, playground="CastleCrasherPlus")]
    goal_output = goal_profiles_from_events(goal_events, session_id="synthetic/session",
        outcomes_by_run_index={0: {"playground_data": {"weight_cleared": 700},
                                   "end_status": "completed"}})
    goal_distances = compute_run_edit_distances(goal_events)["runs"]
    goal_triggers = detect_run_triggers_by_playground(goal_distances, wheel_spin="wheel_spin-dayg")
    print("\n" + BAR)
    print("7. Goal evidence joined to learner-model run indices")
    print(BAR)
    for evidence, distance in zip(goal_output["runs"], goal_distances):
        assert evidence["index"] == distance["index"]
        triggers = [name for name, index, detail in goal_triggers if index == evidence["index"]]
        print(f"  run {evidence['index']}: {evidence['status']}, distance={distance['edit_distance']}, triggers={triggers}")
    assert [x["status"] for x in goal_output["runs"]] == ["profiled", "unsupported_playground", "profiled"]
    assert goal_output["runs"][0]["profile"]["outcome_available"]
    assert not goal_output["runs"][2]["profile"]["outcome_available"]
    print("end-to-end OK")


if __name__ == "__main__":
    main()
