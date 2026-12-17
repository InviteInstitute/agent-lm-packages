"""Drive the real goal stream through the operations in GoalStream.tla."""

import json

from hypothesis import settings, strategies as st
from hypothesis.stateful import RuleBasedStateMachine, invariant, precondition, rule

from goal_strategy import GoalProfileStream
from goal_strategy.tests.test_event_adapter import event

WEIGHTS = st.sampled_from([0, 1, 1999, 2000, 2001])
RELEASED = object()


def outcome(kg):
    return {"playground_data": {"weight_cleared": kg}}


def recorded_weight(run):
    [weight] = [
        i for g in run["profile"]["goals"] for i in g["attainment"] if i["name"] == "weight_cleared"
    ]
    return weight


class StreamHistory(RuleBasedStateMachine):
    def __init__(self):
        super().__init__()
        self.stream = GoalProfileStream("session")
        self.expected = []
        self.diagnostics = []

    @rule(kg=st.none() | WEIGHTS)
    def push(self, kg):
        self.stream.push(event(), outcome=None if kg is None else outcome(kg))
        self.expected.append(kg)

    @rule(index=st.integers(0, 6), kg=WEIGHTS)
    def associate(self, index, kg):
        updated = self.stream.associate_outcome(index, outcome(kg))
        if index >= len(self.expected):
            reason = "outcome_without_run"
        elif self.expected[index] is RELEASED:
            reason = "outcome_run_released"
        else:
            self.expected[index] = kg
            assert updated is self.stream.runs[index]
            return
        assert updated is None
        self.diagnostics.append({"index": index, "reason": reason})

    @precondition(lambda self: bool(self.expected))
    @rule(data=st.data())
    def release(self, data):
        index = data.draw(st.integers(0, len(self.expected) - 1))
        self.stream.release(index)
        self.expected[index] = RELEASED

    @invariant()
    def profile_matches_history(self):
        assert self.stream.diagnostics == self.diagnostics
        for index, (run, kg) in enumerate(zip(self.stream.runs, self.expected, strict=True)):
            if kg is RELEASED:
                assert run is None
                continue
            assert run["index"] == index
            assert json.loads(run["program_id"]) == ["session", index]
            assert run["status"] == "profiled"
            weight = recorded_weight(run)
            assert weight["value"] == kg
            assert weight["abstained"] == (kg is None)


TestStreamHistory = StreamHistory.TestCase
TestStreamHistory.settings = settings(max_examples=80, stateful_step_count=25, deadline=None)


def test_late_weight_changes_day1_history_without_changing_dayg():
    """Recompute from the profiles available now, including corrections."""
    from learner_models import compute_run_edit_distances, detect_run_triggers_by_playground

    events = [event() for _ in range(5)]
    runs = compute_run_edit_distances(events)["runs"]
    stream = GoalProfileStream("session")
    for ev in events:
        stream.push(ev)

    for index, kg, expected in [(4, 1500, [4]), (3, 0, [3]), (0, 2000, [])]:
        stream.associate_outcome(index, outcome(kg))
        for run, result in zip(runs, stream.runs, strict=True):
            assert run["index"] == result["index"]
            run["weight_cleared"] = recorded_weight(result)["value"]
        for name, wanted in (("wheel_spin-day1", expected), ("wheel_spin-dayg", [3])):
            fires = detect_run_triggers_by_playground(runs, wheel_spin=name)
            assert [i for t, i, _ in fires if t == name] == wanted
