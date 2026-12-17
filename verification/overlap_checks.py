"""Which sets of momentary triggers can fire together on the last run?

Ask Z3 for a witness for every subset and replay every satisfiable answer
through the public Python API. Use eight comparisons in one playground.
"""

from itertools import product

import pytest
from z3 import And, IntVector, Or, Solver, sat, unsat

from learner_models import detect_run_triggers_by_playground


@pytest.mark.parametrize(
    "playground,threshold",
    [
        ("RoverRescue", 3),
        ("CoralReefRescue", 5),
        ("CastleCrasherPlus", 6),
        ("Other", 6),
    ],
)
@pytest.mark.parametrize("wheel", ["wheel_spin-day1", "wheel_spin-dayg"])
def test_trigger_combinations(playground, threshold, wheel):
    reruns = 3
    edits = IntVector("edit", 8)
    solver = Solver()
    solver.add(*(e >= 0 for e in edits))
    # The current streak must reach its threshold for the first time.
    rules = {
        wheel: And(edits[-reruns - 1] > 0, *[e == 0 for e in edits[-reruns:]]),
        "resilience": And(edits[-1] > 0, *[e == 0 for e in edits[-5:-1]]),
        "explorer": edits[-1] >= 13,
        "iterative": And(edits[-threshold - 1] == 0, *[e > 0 for e in edits[-threshold:]]),
    }
    # -1 represents missing telemetry. A missing result at the threshold
    # can defer Day 1 to a later rerun, so cover every eligible streak length.
    kg = IntVector("kg", len(edits) + 1)
    solver.add(*(w >= -1 for w in kg))
    if wheel == "wheel_spin-day1":
        rules[wheel] = And(
            *[w < 2000 for w in kg],
            kg[-1] >= 0,
            *[e == 0 for e in edits[-reruns:]],
            # An earlier measured third (or later) rerun needs a subsequent edit.
            *[
                Or(kg[i] == -1, *[e > 0 for e in edits[i - reruns :]])
                for i in range(reruns, len(edits))
            ],
        )
    possible = set()
    for flags in product((False, True), repeat=len(rules)):
        wanted = tuple(name for name, on in zip(rules, flags) if on)
        result = solver.check(*(rule == on for rule, on in zip(rules.values(), flags)))
        if result == unsat:
            continue
        assert result == sat, solver.reason_unknown()
        possible.add(wanted)
        model = solver.model()
        distances = [None] + [model[e].as_long() for e in edits]
        runs = [{"playground": playground, "edit_distance": ed} for ed in distances]
        for run, w in zip(runs, kg, strict=True):
            value = model[w].as_long()
            run["weight_cleared"] = None if value == -1 else value
        fires = detect_run_triggers_by_playground(runs, wheel_spin=wheel)
        assert tuple(t for t, i, _ in fires if i == len(edits)) == wanted, distances

    assert possible == {
        (),
        (wheel,),
        ("resilience",),
        ("explorer",),
        ("iterative",),
        ("resilience", "explorer"),
        ("explorer", "iterative"),
    }
