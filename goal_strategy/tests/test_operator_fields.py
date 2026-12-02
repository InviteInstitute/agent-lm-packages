"""Per-operator field names (OI-31, 2026-08-31). and_or, math, comparison and
range once read a field named OPERATOR that no corpus block carries, so each
silently returned its default. capabilities.yaml's pg_operator_ prefix claim
points here."""
from xml.sax.saxutils import escape

import pytest

from goal_strategy.tests.test_hat_execution import workspace
from goal_strategy.tests.test_scheduler import coop, started


def _num(slot, n):
    return (f'<value name="{slot}"><shadow type="math_number">'
            f'<field name="NUM">{n}</field></shadow></value>')


def _cmp(a, op, b):
    return ('<block type="pg_operator_comparison">'
            f'<field name="COMPARISON">{escape(op)}</field>{_num("NUM1", a)}{_num("NUM2", b)}</block>')


def _value_of(reporter):
    body = ('<block type="pg_variables_set_variable" id="sv"><field name="VARIABLE">v</field>'
            f'<value name="VALUE">{reporter}</value></block>')
    return coop(workspace(started("A", body))).variables["v"]


@pytest.mark.parametrize("op,expected", [("+", 9), ("-", 3), ("*", 18), ("/", 2)])
def test_math_reads_the_math_field(op, expected):
    block = (f'<block type="pg_operator_math"><field name="MATH">{op}</field>'
             f'{_num("NUM1", 6)}{_num("NUM2", 3)}</block>')
    assert _value_of(block) == expected


@pytest.mark.parametrize("op,expected", [("<", True), (">", False), ("=", False)])
def test_comparison_reads_the_comparison_field(op, expected):
    assert bool(_value_of(_cmp(1, op, 2))) is expected


@pytest.mark.parametrize("value,expected", [(150, True), (50, False), (250, False)])
def test_range_tests_num1_against_both_bounds(value, expected):
    block = ('<block type="pg_operator_range">'
             '<field name="COMPARISON1">&gt;</field><field name="COMPARISON2">&lt;</field>'
             f'{_num("NUM1", value)}{_num("NUM2", 100)}{_num("NUM3", 200)}</block>')
    assert bool(_value_of(block)) is expected


@pytest.mark.parametrize("check,expected", [("or", True), ("and", False)])
def test_and_or_reads_the_check_field(check, expected):
    block = (f'<block type="pg_operator_and_or"><field name="CHECK">{check}</field>'
             f'<value name="OPERAND1">{_cmp(1, "<", 2)}</value>'
             f'<value name="OPERAND2">{_cmp(2, "<", 1)}</value></block>')
    assert bool(_value_of(block)) is expected
