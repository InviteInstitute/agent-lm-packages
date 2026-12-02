"""Bugs found by the line-by-line review of fix/deep-scan."""
from goal_strategy.detector.parsing.parse_blocks import parse_workspace
from goal_strategy.detector.simulation.simulate_path import simulate_path
from goal_strategy.tests.test_hat_execution import drive_for, workspace
from goal_strategy.tests.test_oi23_builds import _call, _definition
from goal_strategy.tests.test_scheduler import coop, ctx, started


def num(n):
    return f'<shadow type="math_number"><field name="NUM">{n}</field></shadow>'


def repeat(n, body, i="r", nxt=""):
    return (f'<block type="pg_control_repeat" id="{i}"><value name="TIMES">{num(n)}</value>'
            f'<statement name="SUBSTACK">{body}</statement>'
            + (f"<next>{nxt}</next>" if nxt else "") + "</block>")


def eq(a, b):
    return (f'<block type="pg_operator_comparison"><field name="COMPARISON">==</field>'
            f'<value name="NUM1">{num(a)}</value><value name="NUM2">{num(b)}</value></block>')


def until(cond, body, i="u", nxt=""):
    c = f'<value name="CONDITION">{cond}</value>' if cond else ""
    return (f'<block type="pg_control_repeat_until" id="{i}">{c}'
            f'<statement name="SUBSTACK">{body}</statement>'
            + (f"<next>{nxt}</next>" if nxt else "") + "</block>")


def seq(xml):
    return simulate_path(parse_workspace(xml, "t"), ctx())


BREAK = '<block type="pg_control_break" id="brk"/>'


def test_a_later_loop_that_finishes_keeps_an_earlier_cap():
    xml = workspace(started("A", repeat(50, drive_for(1), nxt=until(eq(1, 1), drive_for(1)))))
    for sim in (seq(xml), coop(xml)):
        assert sim.loop_was_capped and len(sim.loop_cap_steps) == 1


def test_a_forever_that_breaks_leaves_no_cap_step():
    forever = (f'<block type="pg_control_forever" id="f"><statement name="SUBSTACK">'
               f'{BREAK}</statement></block>')
    sim = seq(workspace(started("A", repeat(50, drive_for(1), nxt=forever))))
    assert sim.loop_was_capped and sim.loop_cap_steps == [0]


def counted(var, stop, i):
    """repeat until <var == stop> { change var by 1; drive 1 mm }"""
    get = f'<block type="pg_variables_variable"><field name="VARIABLE">{var}</field></block>'
    cond = (f'<block type="pg_operator_comparison"><field name="COMPARISON">==</field>'
            f'<value name="NUM1">{get}</value><value name="NUM2">{num(stop)}</value></block>')
    change = (f'<block type="pg_variables_change_variable" id="c{i}"><field name="VARIABLE">{var}</field>'
              f'<value name="VALUE">{num(1)}</value><next>{drive_for(1)}</next></block>')
    return until(cond, change, i=i)


def test_interleaved_threads_keep_each_loops_cap():
    # the cooperative scheduler interleaves the threads, so the two loops
    # that finish close after the third thread's capped repeat has opened
    xml = workspace(started("A", counted("a", 4, "ua")), started("B", counted("b", 9, "ub")),
                    started("C", repeat(50, drive_for(1))))
    sim = coop(xml)
    assert sim.loops_exercised == {"ua": 4, "ub": 9, "r": 20}
    assert sim.loop_was_capped and len(sim.loop_cap_steps) == 1


def test_a_disabled_my_block_definition_never_runs():
    disabled = _definition("go", drive_for(300)).replace(
        'type="procedures_definition"', 'type="procedures_definition" disabled="true"')
    only = workspace(started("A", _call("go")), disabled)
    assert seq(only).net_displacement_from_spawn == 0
    both = workspace(started("A", _call("go")), disabled,
                     _definition("go", drive_for(100), i="def2"))
    assert round(seq(both).net_displacement_from_spawn) == 100


def test_empty_boolean_slots_read_false():
    loop = (f'<block type="pg_control_while" id="w">'
            f'<statement name="SUBSTACK">{drive_for(10)}</statement></block>')
    assert seq(workspace(started("A", loop))).net_displacement_from_spawn == 0

    def gate(cond):
        return (f'<block type="pg_control_if_then" id="i"><value name="CONDITION">{cond}</value>'
                f'<statement name="SUBSTACK">{drive_for(100)}</statement></block>')
    empty_or = '<block type="pg_operator_and_or"><field name="CHECK">or</field></block>'
    empty_not = '<block type="pg_operator_not"/>'
    assert seq(workspace(started("A", gate(empty_or)))).net_displacement_from_spawn == 0
    assert round(seq(workspace(started("A", gate(empty_not)))).net_displacement_from_spawn) == 100


def test_a_tied_abstain_subtag_is_mixed_in_every_process():
    import subprocess
    import sys
    code = ("from types import SimpleNamespace as N\n"
            "from goal_strategy.battery_rollup import _flat_score\n"
            "c = lambda r: N(name='x', abstained=True, abstain_reason=r, value=None)\n"
            "rep = N(scenarios=[N(checks=[c('test_not_activated'), c('encounter_not_reached')])])\n"
            "print(_flat_score(rep, 'x')[3])")
    seen = {subprocess.run([sys.executable, "-c", code], capture_output=True, text=True,
                           env={"PYTHONHASHSEED": str(seed)}, check=True).stdout.strip()
            for seed in range(6)}
    assert seen == {"mixed"}


def test_a_zero_drive_does_not_swallow_the_other_clusters():
    from goal_strategy.rubric_evidence import _value_clusters
    assert _value_clusters([0, 200, 800], 5) == 3
    assert _value_clusters([0, 0.0], 5) == 1


def test_duplicated_sequences_skip_code_after_a_forever():
    from goal_strategy.rubric_evidence import code_evidence
    from goal_strategy.tests.test_hat_execution import turn_for
    dead = drive_for(10, f"<next>{turn_for(90, f'<next>{drive_for(20)}</next>')}</next>")
    dead = drive_for(30, f"<next>{turn_for(45, f'<next>{dead}</next>')}</next>")
    forever = ('<block type="pg_control_forever" id="f"><statement name="SUBSTACK">'
               f'{drive_for(5)}</statement><next>{dead}</next></block>')
    xml = workspace(started("A", forever))
    program = parse_workspace(xml, "t")
    assert code_evidence(program, seq(xml)).duplicated_sequence_count == 0


def test_online_rubric_takes_the_down_eye_only_route():
    from goal_strategy import goal_profile
    from goal_strategy.execution import prepare_execution
    from goal_strategy.rubric_online import rubric_dimensions, rubric_to_dict
    from goal_strategy.testcases import run_battery
    from goal_strategy.tests.test_battery_evidence import RED
    gate = (f'<block type="pg_control_if_then" id="i"><value name="CONDITION">{RED}</value>'
            f'<statement name="SUBSTACK">{drive_for(10)}</statement></block>')
    xml = workspace(started("A", drive_for(100, f"<next>{gate}</next>")))
    routed = run_battery(xml, "t", collect_sims=True, rubric_channel=True,
                         families={"t2_boundary", "t3_block_boundary", "t6_reengagement"})
    ex = prepare_execution(xml, "t", None, "castle_crashers")
    want = rubric_to_dict(rubric_dimensions(ex.program, ex.context.full_sim, "t",
                                            ex.config.config_version, report=routed))
    got = goal_profile(xml, program_id="t", include_rubric=True)["rubric"]
    assert got == want


def test_bracket_sims_share_the_nominal_clock_and_budget(monkeypatch):
    import goal_strategy.execution as ex
    calls = []
    real = ex.simulate_path

    def spy(*a, **kw):
        calls.append(kw)
        return real(*a, **kw)
    monkeypatch.setattr(ex, "simulate_path", spy)
    xml = workspace(started("A", drive_for(100)), started("B", drive_for(50)))
    ex.prepare_execution(xml, "t", None, "castle_crashers", run_duration_s=5.0)
    assert len(calls) == 3
    assert all(kw.get("time_budget_s") == 5.0 for kw in calls)


def test_a_malformed_rung_edge_is_a_config_error():
    import pytest
    from goal_strategy.config import ConfigError, _parse_rungs
    for node in ({"edges": ["abc"]}, {"edges": None}, {"edges": [1, "x"]}):
        with pytest.raises(ConfigError, match="edges"):
            _parse_rungs({**node, "labels": ["a", "b"], "direction": "lower_is_better"},
                         {}, {}, "t")


def test_a_my_block_called_with_an_argument_counts_as_parameterized():
    # VEX writes argument ids on the call and argument names only on the
    # definition's prototype. Reading argumentnames from the call made every
    # parameterized call count as 0, and the combiner never saw the count.
    from goal_strategy.detector.parsing.parse_blocks import parse_workspace
    from goal_strategy.rubric_combiner import _run_features
    from goal_strategy.rubric_evidence import code_evidence, code_evidence_row
    mut = ('<mutation xmlns="http://www.w3.org/1999/xhtml" proccode="go %s" '
           'argumentids="[&quot;a1&quot;]"{extra}></mutation>')
    call = ('<block type="procedures_call" id="c">' + mut.format(extra="")
            + '<value name="a1"><shadow type="math_number"><field name="NUM">300</field>'
            '</shadow></value></block>')
    definition = ('<block type="procedures_definition" id="d"><statement name="custom_block">'
                  '<shadow type="procedures_prototype" id="dp">'
                  + mut.format(extra=' argumentnames="[&quot;mm&quot;]"')
                  + '</shadow></statement><next><block type="pg_drivetrain_drive_for" id="dr">'
                  '<field name="DIRECTION">fwd</field><field name="UNITS">mm</field>'
                  '<value name="AMOUNT"><shadow type="math_number"><field name="NUM">100</field>'
                  '</shadow></value></block></next></block>')
    xml = ('<xml xmlns="https://developers.google.com/blockly/xml">'
           f'<block type="pg_events_when_started" id="h"><next>{call}</next></block>'
           f'{definition}</xml>')
    program = parse_workspace(xml, "param")
    from goal_strategy.detector.simulation.simulate_path import simulate_path
    from goal_strategy.tests.test_rubric_evidence import _ctx
    ce = code_evidence(program, simulate_path(program, _ctx()))
    assert ce.procedure_metrics["parameterized_calls"] == 1
    row = code_evidence_row(ce, program, "r", "v", [], 10.0, {}, {})
    assert row["procedure_parameterized"] == 1
    prod = {k: str(v) for k, v in row.items()}
    assert _run_features([], prod)["production.procedure_reused_or_parameterized"] is True
