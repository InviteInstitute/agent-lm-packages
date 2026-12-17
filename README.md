# agent-lm-packages

This repository has three small, **pure** Python packages. They change the block event stream of a
VEX (VEXcode VR) student into data that an agent can use:

- The current workspace
- Behavioral triggers
- Goal evidence with explicit uncertainty

The packages use no database and no web framework. Each package takes plain data and returns plain
data, so any host (reflecks, the agent server, a notebook) can drive them.

Each folder has its own README. To install all three packages, run `pip install .` from the
repository root.

## The three packages

| Folder | What it does | Deps | Status |
|---|---|---|---|
| [`log_parser_delta_engine/`](log_parser_delta_engine/) | Rebuilds the current VEX workspace from a log stream (or one project XML). Renders the workspace as pseudo-code (compact and readable), with live code split from orphans. | stdlib | populated |
| [`learner_models/`](learner_models/) | Per-run edit distances (APTED), the 5 behavioral triggers, and session episodes. | `apted` | populated |
| [`goal_strategy/`](goal_strategy/) | Goal profiles, simulation, timelines, sensor battery and optional review tools. | `pyyaml`, plus analysis/UI extras | populated |

## How they fit together

```mermaid
flowchart LR
    A["VEX event stream<br/>runProject, blockMoved, loadProject, ..."] --> B[log_parser_delta_engine]
    A --> C[learner_models]

    B --> D[current workspace]
    D --> E["LLM prompt<br/><i>what is the code now?</i>"]

    C --> F[edit distance per run]
    F --> G["triggers (5)"]
    G --> H["episodes<br/><i>what is the student doing?</i>"]

    A --> I["goal_strategy<br/>goal evidence per run"]
    I --> J["host joins evidence by run index"]
    G --> J
```

## Two workspace renderers

Both renderers are in `log_parser_delta_engine`. They render the same VEX workspace as pseudo-code,
for two audiences. The names use one pattern, `generate_<style>_<form>`, so the name of a call shows
which renderer it needs.

| Renderer | Audience | What it does |
|---|---|---|
| `generate_compact_prompt` | LLM | Makes a token-cheap listing split into `[Active]` (a hat stack or a called My Block) and `[Orphaned]`. Removes noisy `pg_`/`aim_`/`mixed_` prefixes. Does no name lookup. Folds value-slot literals (drive distance, turn degrees) into parent fields. |
| `generate_readable_text` / `generate_readable_lines` | Human | Uses full display names from `vex_blocks.json`, infix operators (`A < B`), tidied enums (`fwd` to `forward`), inline reporter values and `else:` branch labels. Shows live stacks first, and orphans after them under `not connected (won't run):`. |

`generate_compact_prompt_from_project` takes the raw `content.project` value of a VEX log event
and extracts the workspace XML internally.

Use **compact** when you build an LLM prompt, to spend tokens on structure and not on prose. Use
**readable** when you show the code to a person.

## What the outputs look like

Every snippet below is real output from the current code. The workspace is a `when started` stack
that drives a square, plus one loose `drive reverse` block that is not attached to anything.

### Compact prompt (for an LLM)

```python
generate_compact_prompt(workspace_xml)
```

```text
[Active]
 events_when_started
  control_repeat (TIMES=4)
   drivetrain_drive_for (DIRECTION=fwd,UNITS=mm,DISTANCE=300)
   drivetrain_turn_for (TURNDIRECTION=right,ANGLE=90)
[Orphaned]
 drivetrain_drive_for (DIRECTION=rev,UNITS=mm,DISTANCE=100)
```

### Readable pseudo-code (for a person)

```python
generate_readable_text(workspace_xml)
```

```text
when started
repeat times 4
  drive for forward, mm, distance 300
  turn for right, angle 90

not connected (won't run):
  drive for reverse, mm, distance 100
```

### Edit distance per run

The first run has nothing to compare with, so its distance is `None`. Changes to orphan blocks do
not count, because they never run.

```python
compute_run_edit_distances(events)
```

```python
{"runs": [
    {"index": 0, "edit_distance": None, "ts": 0,   "playground": "RoverRescue"},
    {"index": 1, "edit_distance": 1,    "ts": 60,  "playground": "RoverRescue"},
    {"index": 2, "edit_distance": 1,    "ts": 120, "playground": "RoverRescue"},
]}
```

### Triggers

Each fire is a `(trigger_type, run_index, detail)` tuple. Here the student ran the same code four
times in a row.

```python
detect_run_triggers_by_playground(runs, wheel_spin="wheel_spin-dayg")
```

```python
[("wheel_spin-dayg", 3, {"label": "Wheel-spinning-dayg", "value": "3 identical reruns"})]
```

Choose a [Shan study variant](learner_models/README.md#shan-study) on every call.
Both use three unchanged reruns. Day G ignores weight. For Day 1, supply each run's
`weight_cleared` in kg and select `wheel_spin="wheel_spin-day1"` to check the 2,000 kg goal.

The `inactive` trigger has its own call and returns the same tuple shape.

```python
detect_inactive_trigger(last_event_at, now=now, last_inactive_fire=None)
# ("inactive", -1, {"label": "Inactive", "value": "idle 10m"})
```

### Episodes and pauses

```python
episodes, pauses = segment_session(events)
```

```python
episodes[0]
# {"episode_type": "RUN", "boundary": "soft", "start_idx": 0, "end_idx": 1,
#  "start_ts": 0, "end_ts": 0, "event_count": 1, "soft_indices": []}

pauses
# [{"after_idx": 2, "duration": 580, "episode_type": "INACTIVE_PAUSE", "boundary": "hard"}]
```

### Goal evidence

One entry per run, in the same index order as `compute_run_edit_distances`, so a host can join the
two lists by `index`. This run drives forward 600 mm in Castle Crashers, and the host passed in
`weight_cleared=700` from the playground.

```python
goal_profiles_from_events(events, session_id="student/session",
                          outcomes_by_run_index={0: {"playground_data": {"weight_cleared": 700}}})
```

```python
{"runs": [{
    "index": 0, "ts": 1690000000.0, "playground": "CastleCrasherPlus",
    "status": "profiled",   # or "invalid_input", "unsupported_playground", "engine_error"
    "reason": None,
    "program_id": '["student/session",0]',
    "profile": {
        "outcome_available": True,
        "orphan_block_count": 0,
        "goals": [...],              # one entry per goal, shown below
        ...
    },
    "timeline": None, "battery": None, "rubric": None, "rollup": None,   # opt-in extras
    ...
 }],
 "diagnostics": []}
```

Each goal lists `intent` (what the code tries to do) and `attainment` (what happened). Every
indicator says which channel it came from, its value, the rung that value lands on, and whether it
abstained. Here are the indicators of that run, one per line.

```text
goal                   kind        indicator                  channel     value   rung
playground_engagement  attainment  robot_moved                simulation  600.0   moved
engage_plow            intent      magnet_activation_intent   code        None    absent
engage_plow            intent      plow_approach_intent       simulation  1147.8  never_close
engage_plow            attainment  plow_proximity_execution   simulation  None    not_armed
clear_debris_zone      intent      debris_zone_coverage       simulation  0.005   negligible
clear_debris_zone      attainment  weight_cleared             outcome     700.0   initial_goal
remain_on_island       attainment  on_island_observed         outcome     None    (abstained: gps_unavailable)
remain_on_island       attainment  on_island_sim              simulation  on_island  on_island
```

One indicator in full looks like this.

```python
{"name": "weight_cleared", "channel": "outcome", "value": 700.0, "rung": "initial_goal",
 "rung_edges": [0.001, 701.0, 2501.0, 4000.0],
 "rung_labels": ["none", "initial_goal", "med_goal", "high_goal", "advanced_goal"],
 "direction": "higher_is_better", "absent_label": None,
 "abstained": False, "abstain_reason": None, "flags": []}
```

### Live goal evidence, one event at a time

`python examples/realtime.py` pushes events into `GoalProfileStream`. A `playgroundData` event that
arrives after a run gets attached to that run, which re-scores it.

```text
  run 0: profiled     moved=moved      weight_cleared=abstain:outcome_field_absent [no-outcome]
  run 1: profiled     moved=moved      weight_cleared=abstain:outcome_field_absent [no-outcome]
  .... playgroundData (no run profiled)
       -> associating outcome with run 1 (arrived after the run):
  run 1: profiled     moved=moved      weight_cleared=initial_goal     [outcome]
  run 2: profiled     moved=moved      weight_cleared=abstain:outcome_field_absent [no-outcome]
```

## Data contract (what you feed in)

The integration APIs read the same parsed VEX log event, a dict with three keys:

```python
{"event_type": "runProject",        # str,   the VEX eventType
 "content": {...parsed VEX log...}, # dict,  carries project.workspace + playground
 "ts": 1690000000.0}                # float, epoch seconds (or None)
```

Each function reads only what it needs:

| Function | Reads | Returns |
|---|---|---|
| `compute_run_edit_distances(events)` | `runProject` events, their `content` (`project.workspace`, `playground`) and `ts` | `{"runs": [{"index", "edit_distance", "ts", "playground"}]}` |
| `detect_run_triggers_by_playground(runs, wheel_spin=...)` | the `runs` list above and a required choice of `wheel_spin-day1` or `wheel_spin-dayg` | `[(trigger_type, run_index, detail)]` |
| `segment_session(events)` | every event's `event_type` + `ts` (ignores `content`) | `(episodes, pauses)` |
| `generate_compact_prompt(xml_string)` | one workspace XML string | pseudo-code `str`, or `None` if empty |
| `generate_compact_prompt_from_project(project)` | the `content.project` value (dict or JSON string) | pseudo-code `str`, or `None` if empty |

The host supplies these events, through an adapter from wherever it stores them. Nothing in this
repository touches a DB. The one stateful trigger, `inactive`, leaves its two DB touch-points to
the caller. See [`learner_models/README.md`](learner_models/README.md).

[`examples/end_to_end.py`](examples/end_to_end.py) is a runnable walkthrough. It feeds synthetic
event streams through all three packages. Goal evidence does not select feedback or change
learner-model triggers.

A host can also produce goal evidence **online**, one event at a time, to get a profile the moment
each run finishes. `goal_strategy.GoalProfileStream` receives events as they arrive. It gives the
same runs that the batch call produces for the same prefix. See
[`examples/realtime.py`](examples/realtime.py) and the goal_strategy README.

## Install / test

```bash
pip install .                            # Python 3.10+, all three core packages
python -m pytest -q test_smoke.py        # log parser and learner-model smoke tests
ruff check .                             # pyflakes rules, set in pyproject.toml
python examples/end_to_end.py            # narrated walkthrough with real output
python examples/realtime.py              # online goal profiling, event by event
```

For standalone goal validation, install `.[dev]` and run `python -m pytest -q -m "not corpus"`.
[goal_strategy/README.md](goal_strategy/README.md) covers associated-outcome APIs, optional tools,
external data paths and full-corpus qualification.

## Verification

See [Verification](verification/README.md) for the bounded trigger checks, symbolic
execution and stream model. Run these separately from the ordinary pytest suite.

## Lean proofs

`lean/` holds Lean 4 models of the trigger rules, the inactive trigger, the edit cost
model, the session segmenter, the block AST parser, the live-stack search and scoring_ast, with
machine-checked proofs of what they promise. A
proof covers the Lean model, so `test_lean_model.py` runs each model against the Python
on random inputs to keep the two the same.

```bash
cd lean && lake build                    # checks every proof, needs elan (Lean 4)
cd .. && python -m pytest -q test_lean_model.py
```

| File | Proves |
|---|---|
| `Triggers.lean` | the Day G trigger loop matches the rules for each playground stretch, `wheel_spin-dayg` fires once per streak of three or more reruns and iterative fires once per stretch of edits |
| `Inactive.lean` | every stored inactive fire gets its own run index (all -1 or below), a re-alert waits RE_ALERT_SECONDS, a new idle streak fires at once |
| `Cost.lean` | rename costs are symmetric, zero only between equal nodes, never above an insert or delete, and obey the triangle inequality exactly when FIELD_CHANGE_COST ≤ 2 × TYPE_CHANGE_COST |
| `Segment.lean` | episodes are ordered and never overlap, none runs across an INACTIVE_PAUSE, every CODE/RUN/RESET event lands in one, pause lengths stay in their ranges |
| `AstBuilder.lean` | the stack walk root_to_block_ast runs gives the recursive pre-order, and it always builds a forest with "generated_{n}" ids: ids never repeat, each block is a root or hangs off exactly one parent, and every edge goes from an earlier block to a later one, so there is no cycle |
| `Liveness.lean` | split_stacks marks exactly the enabled hats and the My Block definitions reachable from them through calls, and its worklist always finishes |
| `ScoringAst.lean` | the score reads only the live stacks, no disabled or comment block reaches the AST builder at any depth, and when all code runs scoring_ast and xml_to_block_ast give the same AST |
