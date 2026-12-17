# learner_models

This package reads behavioral signals from the VEX event stream of a student:

- How much the code of the student changes per run
- The five intervention triggers
- The session, divided into episodes

The package is pure, with no DB and no framework.

The package needs `apted`. `pip install .` from the repository root installs `apted` automatically.
Everything else is stdlib.

Workspace rendering (compact and readable) is in `log_parser_delta_engine`.

## Pipeline

```python
from learner_models import (
    compute_run_edit_distances, detect_run_triggers_by_playground, segment_session,
)

runs             = compute_run_edit_distances(events)["runs"]  # APTED edit distance per run
fires            = detect_run_triggers_by_playground(runs)     # [(type, run_index, detail), ...]
episodes, pauses = segment_session(events)                     # CODE/RUN/RESET episodes + pauses
```

`events` is one time-ordered list of dicts. Both entry points read the same list:

```python
{"event_type": "runProject",      # str,  the VEX eventType
 "content": {...parsed VEX log...},# dict, carries project.workspace + playground
 "ts": 1690000000.0}              # float epoch seconds (or None)
```

- `compute_run_edit_distances` reads only `runProject` events. It needs their `content`
  (`project.workspace`, `playground`).
- `segment_session` reads only `event_type` and `ts`. It ignores `content`.

### Live hosts: the incremental forms

A host that sees events one at a time should not run the batch calls again over the whole session
on every event. Both batch calls have an incremental twin. The twin gives exactly the same output
for the same events, at a constant cost per event:

```python
from learner_models import RunDistanceStream, SessionSegmenter

runs, segmenter = RunDistanceStream(), SessionSegmenter()
for ev in live_events:
    runs.push(ev)                                # returns the new run dict, or None
    segmenter.push(ev["event_type"], ev["ts"])
runs.runs                                        # == compute_run_edit_distances(events)["runs"]
segmenter.result()                               # == segment_session(events)
segmenter.forget_before(index)                   # optional: keep only a recent window
```

`RunDistanceStream` keeps only the workspace of the previous run. It parses a workspace into an AST
only when it actually computes a distance, so identical re-runs and cached pairs cost a hash.

### Size limits

- The package walks programs without recursion, so a long straight-line program never hits the
  Python recursion limit. (Blockly nests each next block inside the previous block.) APTED itself
  recurses once per tree level, so the package raises the interpreter limit to fit before APTED
  runs.
- APTED is roughly cubic. The package does not compare a pair if either program has more than
  `MAX_DIFF_BLOCKS` (600) blocks. The `edit_distance` of that pair is `None`, like the first run
  after a playground switch. Real runs reach a maximum near 180 blocks.
- Run scoring compares only what runs, so a score of 0 means the robot does exactly
  what it did on the previous run. `test_scoring_policy.py` lists every kind of edit
  with the score it gets.
- Live code uses the same rules as the renderers (`log_parser_delta_engine/liveness.py`).
  That is every stack under an enabled hat (when started, when broadcasted, bumper,
  timer, eye, and Rover Rescue's when under attack and when level up) plus every My
  Block definition live code calls. Detached blocks,
  uncalled definitions and disabled hat stacks do not affect the distance or the
  600-block limit. No live stack means an empty scoring tree.
- A disabled block or a comment block (`aim_other_comment`, `comment_multiline`) inside a live stack is dropped with what is
  inside it, and the block after it moves up. Disabling a block scores like deleting
  it, and adding or editing a comment block scores 0.
- Typed-in values count. The value in a shadow (a number, some text, a dropdown
  default, and any shadow inside it) is copied onto the block that owns the slot, so
  changing drive distance 100 to 150 scores 1 and inserting a drive block scores 1.
  A shadow hidden behind a connected block is skipped, and an edit to a real literal
  block still costs 1, not 2. Plugging a sensor over a number scores 2 (the number
  goes, the sensor comes).
- Which My Block a call runs counts, so swapping two calls is no longer 0.
- Ids, positions, collapsed and inline state, block and workspace comments, variable
  declarations and empty connections never count.
- The cost model (`distance.VexConfig`): inserting or deleting a block costs 1, and so
  does changing one block into another. A block's connection to its parent (next,
  a statement slot, a value slot) is part of the block, so moving a block into a
  loop or to the other branch of an if costs 1, and wrapping a block in a loop costs
  2 (the loop, and the move). A rename costs the largest change it covers, so moving
  a block and changing its number is 1. The apted package is not exact when a rename
  can cost more than an insert or delete, so `distance.py` refuses such constants,
  and `test_robustness.py` checks apted against Zhang-Shasha.
- Every tree hangs off one fixed workspace root, so adding a second stack costs its
  blocks and nothing more.
- Attaching or detaching a stack costs every block in it, since that code starts or
  stops running. Snapping a 13-block stack under a hat is enough for Explorer.
- The general `xml_to_block_ast` parser is unchanged. The batch and live run APIs
  both use `scoring_ast`. Trigger thresholds are unchanged.
- Existing computed scores and downstream triggers must be recomputed to adopt
  this policy. Historical alerts are not rewritten.
- Two runs with identical scored trees return 0 without APTED.
- The distance cache is an LRU of the most recent 50,000 XML pairs, kept apart per AST
  builder (`namespace` in `edit_distance_for`), so a distance computed from
  `xml_to_block_ast` trees is never served to run scoring.

## Output shapes

**`runs`** is a list of dicts, one per `runProject` event:

```python
{"index": int,              # 0-based position among runs
 "edit_distance": int|None, # APTED distance vs previous run (None for first run per playground)
 "ts": float|None,          # the event's timestamp
 "playground": str|None}    # the VEX playground name
```

**`fires`** is a list of `(trigger_type, run_index, detail)` tuples:

```python
("wheel_spin-dayg", 3, {"label": "Wheel-spinning-dayg", "value": "3 identical reruns"})
#  trigger_type: str   run_index: int (global)   detail: {"label": str, "value": str}
```

**`episodes`** is a list of dicts:

```python
{"episode_type": "CODE"|"RUN"|"RESET",  # kind of episode
 "boundary":     "soft",                 # only pauses are hard boundaries
 "start_idx":    int,                    # inclusive index into events
 "end_idx":      int,                    # exclusive index into events
 "start_ts":     float|None,
 "end_ts":       float|None,
 "event_count":  int,
 "soft_indices": [int]}                  # UI events absorbed into this episode
```

**`pauses`** is a list of dicts, sorted by `after_idx`:

```python
{"after_idx":     int,                    # the event index before the gap
 "duration":      float,                  # seconds
 "episode_type":  "INACTIVE_PAUSE"|"POST_RUN_PAUSE",
 "boundary":      "hard"}
```

## The five triggers

Each call checks four run triggers, including one of the two wheel-spinning variants.
The fifth trigger, `inactive`, uses elapsed time.

| trigger | rule | kind | constant |
|---|---|---|---|
| `wheel_spin-dayg` (default) | 3+ zero-edit runs in a row | momentary | `WHEEL_SPIN_ZERO_RUNS` |
| `wheel_spin-day1` | 3+ zero-edit runs in a row with a measured result and the task goal still unmet | momentary | `WHEEL_SPIN_ZERO_RUNS`, `DAY1_GOAL_KG` |
| `resilience` | a real edit right after 4+ zeros (got unstuck) | momentary | `RESILIENCE_ZERO_RUNS` |
| `explorer` | one run with edit_distance 13+ (big rewrite) | momentary | `EXPLORER_EDIT_DISTANCE` |
| `iterative` | 6+ runs with edit_distance 1+ (steady editing) | momentary | `ITERATIVE_DEFAULT_THRESHOLD` (per-playground overrides in `ITERATIVE_THRESHOLDS`) |
| `inactive` | no event for 240s+ | sustained | `INACTIVE_TRIGGER_SECONDS` |

By default the four momentary triggers are pure functions of the edit-distance sequence
(`detect_run_triggers` / `detect_run_triggers_by_playground`). The thresholds are in
`constants.py`. Each fire is `(trigger_type, run_index, detail)`. Dedupe on `run_index`.

`detect_run_triggers_by_playground` divides `runs` into same-playground stretches and runs the
detection on each stretch. The counters reset on a playground switch. Each playground uses its own
`iterative` threshold. The returned `run_index` values stay global.

### Shan study

Choose one wheel-spinning detector per call. The other triggers keep their usual rules.
Day G is the default.

| `wheel_spin` argument and returned trigger type | When it fires |
|---|---|
| `wheel_spin-day1` | After three unchanged reruns with a recorded weight below 2,000 kg on the triggering run, provided no run has met the goal for this task |
| `wheel_spin-dayg` | After three unchanged reruns, regardless of weight |

The initial run sets the baseline. Both variants can first fire on run index 3.
Each fires once per streak. An edit starts a new streak.

For Day 1, pass the full session and attach the numeric `weight_cleared` in kg from
each run's playground result. The host matches outcomes to runs by index.
A single run at or above 2,000 kg turns off Day 1 for that playground for the rest
of the session, even if the student edits the code or leaves and returns.
A missing or invalid weight delays the trigger until a measured rerun in the same
streak. A recorded zero counts as below the goal.

```python
runs = compute_run_edit_distances(events)["runs"]
for run in runs:
    run["weight_cleared"] = weights_kg_by_run_index.get(run["index"])

day1 = detect_run_triggers_by_playground(runs, wheel_spin="wheel_spin-day1")
dayg = detect_run_triggers_by_playground(runs, wheel_spin="wheel_spin-dayg")
```

For a single task, `detect_run_triggers` accepts the same `wheel_spin` argument.
For Day 1, also pass `weights_kg` with one value per edit distance, including the
initial run. Use `None` for missing results.

## The `inactive` DB seam

`inactive` is stateful, because it fires, re-alerts, then resolves over time. It thus cannot be
fully pure like the other triggers. This package keeps the *decision* pure and leaves the two
storage touch-points to the caller:

```python
from learner_models import detect_inactive_trigger

fire = detect_inactive_trigger(
    last_event_ts,            # read from session events: most recent event timestamp
    now=None,                 # defaults to utcnow
    last_inactive_fire=None,  # read from stored triggers: (run_index, fired_at) of last inactive fire, or None
)
if fire:
    ...        # persist it (dedupe on run_index)
else:
    ...        # if the student is active again, close out any open inactive row
```

The caller provides exactly two things:

- A **read**: the last event time and the last inactive fire.
- A **write**: persist the fire, or resolve the open row on recovery.

The package forces no table shape on the caller.

The first fire uses `run_index = INACTIVE_RUN_INDEX` (-1). Each re-alert steps it down (-2, -3, ...)
after `RE_ALERT_SECONDS` (600s). A `UNIQUE(student, session, type, run_index)` constraint thus
dedupes fires, and a student who never comes back still appears again periodically.

## Modules

| module | public | notes |
|---|---|---|
| `run_sequence.py` | `compute_run_edit_distances`, `RunDistanceStream` | runProject to workspace XML to AST to per-run distance (batch and incremental) |
| `distance.py` | `cached_edit_distance`, `compute_edit_distance` | APTED tree-edit distance, VEX cost model, bounded XML-pair memo |
| `ast_builder.py` | `xml_to_block_ast`, `extract_workspace_xml` | VEX XML into an AST dict |
| `triggers.py` | `detect_run_triggers[_by_playground]`, `is_inactive`, `detect_inactive_trigger` | all 5 triggers (4 momentary + the inactive DB seam above) |
| `episodes.py` | `segment_session`, `SessionSegmenter` | session into episodes + pauses (batch and incremental) |
| `switches.py` | `detect_switches` | identity switches (handle re-casing, class-code change) from the live stream |
| `constants.py` | thresholds + APTED costs | one place for all the tunable numbers |
