"""The Lean proofs in lean/ are about Lean models of the Python. This runs each model
against the Python on random inputs, so a proof can't drift away from the code it
describes. Build the models first with `cd lean && lake build`."""
import json
import random
import subprocess
import xml.etree.ElementTree as ET
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest

from learner_models import detect_inactive_trigger, detect_run_triggers, segment_session
from learner_models.ast_builder import root_to_block_ast
from learner_models.scoring_ast import scoring_ast
from learner_models.distance import _WORKSPACE, AptedNode, VexConfig
from learner_models.triggers import detect_run_triggers_by_playground
from log_parser_delta_engine.liveness import split_stacks

EXE = Path(__file__).parent / "lean" / ".lake" / "build" / "bin" / "diffcheck"
CASES = 3000

pytestmark = pytest.mark.skipif(not EXE.exists(), reason="run `lake build` in lean/ first")


def ask(queries):
    out = subprocess.run([str(EXE)], input="".join(json.dumps(q) + "\n" for q in queries),
                         capture_output=True, text=True, check=True).stdout.splitlines()
    assert len(out) == len(queries)
    return [json.loads(line) for line in out]


def fires(out):
    return [[t, i] for t, i, _ in out]


def edit_distances(rng):
    return [rng.choice([None, 0, 0, 0, 0, 1, 2, 13, rng.randint(1, 30)])
            for _ in range(rng.randint(0, 40))]


def test_triggers_match():
    rng = random.Random(1)
    cases = [(rng.randint(0, 7), edit_distances(rng)) for _ in range(CASES)]
    got = ask([{"fn": "triggers", "thr": thr, "eds": eds} for thr, eds in cases])
    for (thr, eds), lean in zip(cases, got):
        py = detect_run_triggers(eds, iterative_threshold=thr, wheel_spin="wheel_spin-dayg")
        assert lean == fires(py), (thr, eds)


def test_triggers_by_playground_match():
    rng = random.Random(2)
    playgrounds = [None, "CastleCrasherPlus", "CoralReefRescue", "RoverRescue", "Other"]
    cases = []
    for _ in range(CASES):
        runs = []
        for ed in edit_distances(rng):
            if not runs or rng.random() < 0.1:
                pg = rng.choice(playgrounds)
            runs.append({"playground": pg, "edit_distance": ed})
        cases.append(runs)
    got = ask([{"fn": "by_playground", "runs": [[r["playground"], r["edit_distance"]] for r in runs]}
               for runs in cases])
    for runs, lean in zip(cases, got):
        py = detect_run_triggers_by_playground(runs, wheel_spin="wheel_spin-dayg")
        assert lean == fires(py), runs


def test_inactive_match():
    rng = random.Random(3)
    base = datetime(2026, 1, 1, tzinfo=timezone.utc)
    at = lambda s: base + timedelta(seconds=s)  # noqa: E731
    cases = []
    for _ in range(CASES):
        last = rng.choice([None, rng.randint(0, 2000)])
        now = (last or 0) + rng.choice([0, 239, 240, 241, rng.randint(0, 3000)])
        fired_at = now - rng.choice([599, 600, 601, rng.randint(0, 2500)])
        fire = rng.choice([None, [rng.randint(-5, -1), fired_at]])
        cases.append((last, now, fire))
    got = ask([{"fn": "inactive", "last": last, "now": now, "fire": fire}
               for last, now, fire in cases])
    for (last, now, fire), lean in zip(cases, got):
        py = detect_inactive_trigger(None if last is None else at(last), at(now),
                                     None if fire is None else (fire[0], at(fire[1])))
        want = None if py is None else [py[1], int(py[2]["value"].split()[1][:-1])]
        assert lean == want, (last, now, fire)


def random_node(rng):
    if rng.random() < 0.1:
        return None
    fields = sorted({(rng.choice("AB"), rng.choice("12")) for _ in range(rng.randint(0, 2))})
    return [rng.choice(["top", "next", "statement", "value"]), rng.choice([None, "S1", "S2"]),
            rng.choice(["t1", "t2"]), [list(f) for f in fields]]


def apted_node(n):
    if n is None:
        return AptedNode(_WORKSPACE, None, None)
    kind, slot, ty, fields = n
    return AptedNode(ty, (kind, slot), (ty, tuple(tuple(f) for f in fields)))


def test_rename_cost_match():
    rng = random.Random(4)
    cases = [(random_node(rng), random_node(rng)) for _ in range(CASES)]
    got = ask([{"fn": "rename", "a": a, "b": b} for a, b in cases])
    for (a, b), lean in zip(cases, got):
        assert lean == VexConfig().rename(apted_node(a), apted_node(b)), (a, b)


EVENT_TYPES = {"code": "blockMoved", "run_start": "runProject", "run_end": "projectEnd",
               "reset": "loadProject", "playground": "playgroundOpen", "menu": "menuOpen",
               "other": "somethingElse"}


def test_segment_match():
    rng = random.Random(5)
    cases = []
    for _ in range(CASES):
        ts, events = 0, []
        for _ in range(rng.randint(0, 30)):
            ts += rng.choice([0, 1, 5, 6, 100, 299, 300, 301, 86400, 86401, -10])
            events.append([rng.choice(list(EVENT_TYPES)), None if rng.random() < 0.1 else ts])
        cases.append(events)
    got = ask([{"fn": "segment", "events": events} for events in cases])
    for events, lean in zip(cases, got):
        episodes, pauses = segment_session(
            [{"event_type": EVENT_TYPES[k], "ts": t} for k, t in events])
        for ep in episodes:
            assert ep["event_count"] == ep["end_idx"] - ep["start_idx"]
        assert lean == {
            "episodes": [[e["episode_type"], e["start_idx"], e["end_idx"], e["start_ts"],
                          e["end_ts"], e["soft_indices"]] for e in episodes],
            "pauses": [[p["after_idx"], p["duration"], p["episode_type"]] for p in pauses],
        }, events


BLOCK_TYPES = ["pg_events_when_started", "pg_events_when_timer", "pg_events_broadcast",
               "procedures_definition", "procedures_definition", "procedures_call",
               "procedures_call", "procedures_call", "pg_motion_drive", "comment_multiline",
               "aim_other_comment", None]
NAMES = ["p1", "p1", "p2", ""]


def random_block(rng, depth, tag="block", types=BLOCK_TYPES):
    el = ET.Element(tag)
    for key, choices in (("id", ["a", "b", "", "generated_0", "generated_1", None]),
                         ("type", types),
                         ("disabled", [None] * 6 + ["true", "1", "false"]),
                         ("disabled-reasons", [None] * 6 + ["", "MANUAL"])):
        value = rng.choice(choices)
        if value is not None:
            el.set(key, value)
    for _ in range(rng.randint(0, 2)):
        field = ET.SubElement(el, "field")
        name = rng.choice(["NUM", "NUM", "TEXT", "", None])
        if name is not None:
            field.set("name", name)
        field.text = rng.choice([None, "100", " 5 ", "\tabc\n"])
    if el.get("type") == "procedures_call":
        ET.SubElement(el, "mutation", proccode=rng.choice(NAMES))
    if el.get("type") == "procedures_definition":
        proto = ET.SubElement(ET.SubElement(el, "statement", name="custom_block"), "shadow",
                              type="procedures_prototype")
        ET.SubElement(proto, "mutation", proccode=rng.choice(NAMES))
    if depth > 0:
        for _ in range(rng.randint(1, 3)):
            # Shadows mostly hold more shadows, so nested shadow values get exercised.
            kinds = ["value"] * 3 + ["next"] if tag == "shadow" else \
                ["next", "next", "statement", "statement", "value", "comment"]
            container = ET.SubElement(el, rng.choice(kinds))
            if rng.random() < 0.7:
                container.set("name", rng.choice(["SUBSTACK", "NUM", "TEXT"]))
            inner = ["shadow"] * 3 + ["block"] if tag == "shadow" else ["block"] * 4 + ["shadow"]
            for _ in range(rng.randint(0, 2)):
                container.append(random_block(rng, depth - 1, rng.choice(inner)))
    return el


def random_root(rng):
    root = ET.Element("xml")
    for _ in range(rng.randint(0, 5)):
        top = rng.choice([["pg_events_when_started"], ["procedures_definition"], BLOCK_TYPES])
        root.append(random_block(rng, 3, types=top) if rng.random() < 0.9 else ET.Element("variables"))
    return root


def as_json(el):
    return [el.tag, [list(kv) for kv in el.attrib.items()], el.text or "", [as_json(c) for c in el]]


def ast_json(ast):
    return {
        "nodes": [[i, n["type"], [list(kv) for kv in n["fields"].items()]]
                  for i, n in ast["nodes"].items()],
        "edges": [[e["source"], e["target"], e["edge_type"], e["slot"], e["order"]]
                  for e in ast["edges"]],
        "roots": ast["roots"],
    }


def test_ast_match():
    rng = random.Random(6)
    roots = [random_root(rng) for _ in range(CASES)]
    got = ask([{"fn": "ast", "root": as_json(root)} for root in roots])
    for root, lean in zip(roots, got):
        assert lean == ast_json(root_to_block_ast(root)), ET.tostring(root)


def test_scoring_ast_match():
    rng = random.Random(8)
    roots = [random_root(rng) for _ in range(CASES)]
    got = ask([{"fn": "scoring", "root": as_json(root)} for root in roots])
    for root, lean in zip(roots, got):
        assert lean == ast_json(scoring_ast(ET.tostring(root, encoding="unicode"))), \
            ET.tostring(root)


def test_split_stacks_match():
    rng = random.Random(7)
    roots = [random_root(rng) for _ in range(CASES)]
    got = ask([{"fn": "split", "root": as_json(root)} for root in roots])
    for root, lean in zip(roots, got):
        index = {id(el): i for i, el in enumerate(el for el in root if el.tag == "block")}
        active, orphaned = split_stacks(root)
        assert lean == [[index[id(e)] for e in active], [index[id(e)] for e in orphaned]], \
            ET.tostring(root)
