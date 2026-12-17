"""Compare both public entry points with a rule written over whole streaks."""

from itertools import groupby, product

from hypothesis import given, settings, strategies as st

from learner_models import detect_run_triggers, detect_run_triggers_by_playground


def streaks(runs):
    for _, stretch in groupby(enumerate(runs), key=lambda pair: pair[1]["playground"]):
        compared = (
            (i, run["edit_distance"]) for i, run in stretch if run["edit_distance"] is not None
        )
        for unchanged, group in groupby(compared, key=lambda pair: pair[1] == 0):
            if unchanged:
                yield [i for i, _ in group]


def indices(fires, detector):
    return [i for name, i, _ in fires if name == detector]


def test_all_six_run_histories():
    # Six runs can fit at most one three-rerun streak. Exercise every
    # combination of edits, missing weights, zero and the goal boundary.
    for tail in product((0, 1), repeat=5):
        edits = (None,) + tail
        candidates = [i for i in range(3, 6) if edits[i - 2 : i + 1] == (0, 0, 0)]
        for kg in product((None, 0, 1999, 2000, 2001), repeat=6):
            goal = next((i for i, w in enumerate(kg) if w is not None and w >= 2000), 6)
            day1 = [i for i in candidates if i < goal and kg[i] is not None]
            for detector, expected in (("wheel_spin-day1", day1), ("wheel_spin-dayg", candidates)):
                fires = detect_run_triggers(edits, wheel_spin=detector, weights_kg=kg)
                assert indices(fires, detector) == expected[:1], (edits, kg, detector)


@st.composite
def histories(draw):
    # Generate whole stretches so reaching the threshold is common even
    # in sessions with many edits and playground switches.
    history = []
    for _ in range(draw(st.integers(1, 7))):
        pg = draw(st.sampled_from(["RoverRescue", "CastleCrasherPlus"]))
        edit = draw(st.sampled_from([None, 0, 1, 12, 13, 1200]))
        tail = draw(st.lists(st.sampled_from([0, 0, 0, None]), max_size=12))
        for ed in [edit, *tail]:
            kg = draw(
                st.none() | st.sampled_from([0, 1999.99, 2000, 2000.01]) | st.integers(0, 8100)
            )
            history.append((ed, pg, kg))
    return history


@settings(max_examples=400, deadline=None)
@given(histories())
def test_playground_streaks(history):
    runs = [{"edit_distance": ed, "playground": pg, "weight_cleared": kg} for ed, pg, kg in history]
    # Find the first success for each task independently of streak boundaries.
    goals = {}
    for i, (_, pg, kg) in enumerate(history):
        if kg is not None and kg >= 2000:
            goals.setdefault(pg, i)
    day1, dayg = [], []
    for zeros in streaks(runs):
        dayg.extend(zeros[2:3])
        for i in zeros[2:]:
            _, pg, kg = history[i]
            if kg is not None and i < goals.get(pg, len(history)):
                day1.append(i)
                break
    for detector, expected in (("wheel_spin-day1", day1), ("wheel_spin-dayg", dayg)):
        fires = detect_run_triggers_by_playground(runs, wheel_spin=detector)
        assert indices(fires, detector) == expected
