"""Symbolic execution through the public trigger API on fixed session shapes."""

import pytest
from crosshair.core_and_libs import MessageType, analyze_function, run_checkables
from crosshair.options import AnalysisOptionSet

from learner_models import detect_run_triggers


def recovery(edit: int) -> bool:
    """pre: 0 <= edit <= 14
    post: __return__
    """
    fires = detect_run_triggers([None, 0, 0, 0, 0, edit], wheel_spin="wheel_spin-dayg")
    names = [name for name, i, _ in fires if i == 5]
    return ("resilience" in names) == (edit > 0) and ("explorer" in names) == (edit >= 13)


def split_streak(edit: int) -> bool:
    """pre: 0 <= edit <= 14
    post: __return__
    """
    fires = detect_run_triggers([None] + [0] * 3 + [edit] + [0] * 3, wheel_spin="wheel_spin-dayg")
    indices = [i for name, i, _ in fires if name == "wheel_spin-dayg"]
    return indices == ([3, 7] if edit > 0 else [3])


def day1(initial: int, current: int) -> bool:
    """pre: initial >= 0 and current >= 0
    post: __return__
    """
    fires = detect_run_triggers(
        [None, 0, 0, 0, 0],
        wheel_spin="wheel_spin-day1",
        weights_kg=[initial, None, None, None, current],
    )
    indices = [i for name, i, _ in fires if name == "wheel_spin-day1"]
    return indices == ([4] if initial < 2000 and current < 2000 else [])


def steady_edits(threshold: int) -> bool:
    """pre: threshold > 0
    post: __return__
    """
    edits = [None, 1, 1, 1, 0, 1, 1]
    fires = detect_run_triggers(edits, iterative_threshold=threshold, wheel_spin="wheel_spin-dayg")
    indices = [i for name, i, _ in fires if name == "iterative"]
    expected = [threshold] if threshold <= 3 else []
    if threshold <= 2:
        expected.append(4 + threshold)
    return indices == expected


@pytest.mark.parametrize("contract", [recovery, split_streak, steady_edits, day1])
def test_symbolic_contract(contract):
    options = AnalysisOptionSet(per_condition_timeout=15, report_all=True)
    results = run_checkables(analyze_function(contract, options))
    assert results and all(r.state == MessageType.CONFIRMED for r in results), results
