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


def indices(fires):
    return [i for name, i, _ in fires if name == "wheel_spin"]


def test_all_binary_edit_histories():
    # Include two full streaks separated by an edit and an extra rerun.
    for tail in product((0, 1), repeat=14):
        edits = (None,) + tail
        expected = [
            i
            for i in range(6, len(edits))
            if edits[i - 5 : i + 1] == (0,) * 6 and edits[i - 6] != 0
        ]
        assert indices(detect_run_triggers(edits)) == expected, edits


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
            history.append((ed, pg))
    return history


@settings(max_examples=400, deadline=None)
@given(histories())
def test_playground_streaks(history):
    runs = [{"edit_distance": ed, "playground": pg} for ed, pg in history]
    expected = [zeros[5] for zeros in streaks(runs) if len(zeros) >= 6]
    assert indices(detect_run_triggers_by_playground(runs)) == expected
