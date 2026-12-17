# Verification

Run these checks from the repository root with Python 3.12, Java 21 and
[elan](https://github.com/leanprover/elan). The verification dependencies are
optional. The application does not import them.

```bash
python -m pip install '.[dev,verify]' ruff
ruff check .
(cd lean && lake --wfail build && test -x .lake/build/bin/diffcheck)
python -m pytest -q verification/*_checks.py
python -m pytest -q -m 'not corpus'
```

To run the stream model, use [TLC 1.8.0](https://github.com/tlaplus/tlaplus/releases/tag/v1.8.0).
The [workflow](../.github/workflows/verify.yml) downloads the JAR and checks its SHA-256 digest.

```bash
java -Xmx512m -XX:+UseParallelGC -cp /path/to/tla2tools.jar tlc2.TLC -workers 1 -config verification/GoalStream.cfg verification/GoalStream.tla
```

## What the checks cover

[Lean](../lean/LearnerProofs) proves properties of the models. The Lean trigger model covers Day G.
The Python suite compares the compiled models with the implementation on generated cases.
Build Lean first. Without the executable, pytest skips those comparisons.
The workflow checks for the executable and treats Lean warnings as failures.

[Exhaustive tests](reruns_checks.py) check both variants on all 500,000
six-run histories from five binary edit distances and six weights chosen
from missing, 0, 1,999, 2,000 and 2,001 kg. Day G ignores weight. Day 1
counts every unchanged rerun but waits for a measured result below 2,000 kg.
Any result at or above the goal suppresses later Day 1 fires for that task.
Hypothesis also generates longer histories with
playground switches, large edits and missing comparisons. A missing distance
neither adds to a streak nor breaks it. A playground switch starts a new streak.

[Z3](overlap_checks.py) checks all 16 subsets of the four momentary triggers
at the end of eight comparisons on each of four playgrounds for each variant. Seven subsets
are possible. For each satisfiable subset the test runs a witness through
Python and checks the returned types and their order. Unsatisfiability
applies to the encoded rules within this bound. An unknown result fails.

[CrossHair](symbolic_checks.py) executes fixed session shapes with symbolic
inputs. It checks edits from 0 through 14 around the recovery and explorer
thresholds, rearming after edits, and positive integer thresholds for steady
editing. Another contract checks nonnegative integer weights before and after
three missing weights on Day 1. A timeout, unsatisfied precondition or unconfirmed contract fails.
These checks cannot guarantee correctness on arbitrary sessions.

[TLA+](GoalStream.tla) models the order in which the host pushes runs,
associates outcomes and releases stored inputs. TLC explores up to three
runs, missing results and two distinct weights. Pending reports can arrive
in either order. Identical pending reports share a slot and can be queued
again after delivery. The properties check that run indices stay stable,
released slots stay released and an outcome changes only its target.
The model assumes sequential calls. It makes no promise about eventual
delivery or how the host chooses the correct index.

[Stateful tests](stream_checks.py) exercise those operations on the Python
stream. They check each retained profile and every diagnostic against
the history of calls, including corrections and early or late reports.
The tests use synthetic events. They do not establish how well the
rules identify students who need help.

## Late measurements

The study test also joins profiles from synthetic events to their
run indices. A delayed result can move an earlier Day 1 fire to a different
index, or remove it entirely when a previous run met the goal. Recomputing
the history cannot retract an intervention already delivered by a host.
