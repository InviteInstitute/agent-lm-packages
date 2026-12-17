import Lean.Data.Json
import LearnerProofs

/-! The models as a program, so test_lean_model.py can run them against the Python.
Reads one JSON query per line on stdin and writes one JSON answer per line. -/

open Lean LearnerProofs

def opt {α : Type} (f : Json → Except String α) : Json → Except String (Option α)
  | .null => pure none
  | j => some <$> f j

def arr (j : Json) (k : String) : Except String (List Json) := do
  return (← (← j.getObjVal? k).getArr?).toList

def optJson {α : Type} (f : α → Json) : Option α → Json
  | none => .null
  | some a => f a

def kindName : Triggers.Kind → String
  | .resilience => "resilience"
  | .wheelSpinDayG => "wheel_spin-dayg"
  | .explorer => "explorer"
  | .iterative => "iterative"

def fires (l : List (Triggers.Kind × Nat)) : Json :=
  .arr (l.map fun (k, i) => Json.arr #[.str (kindName k), toJson i]).toArray

def node (j : Json) : Except String (Cost.Node (String × Option String) String (List (String × String))) :=
  match j with
  | .null => pure .workspace
  | _ => do
    let a ← j.getArr?
    let fs ← a[3]!.getArr?
    let fields ← fs.toList.mapM fun f => do
      let p ← f.getArr?
      return ((← p[0]!.getStr?), (← p[1]!.getStr?))
    return .block ((← a[0]!.getStr?), (← opt Json.getStr? a[1]!)) (← a[2]!.getStr?) fields

def ev : String → Except String Segment.Ev
  | "code" => pure .code
  | "run_start" => pure .runStart
  | "run_end" => pure .runEnd
  | "reset" => pure .reset
  | "playground" => pure .playground
  | "menu" => pure .menu
  | "other" => pure .other
  | s => throw s!"unknown event {s}"

def episodeKind : Segment.Kind → String
  | .code => "CODE"
  | .run => "RUN"
  | .reset => "RESET"

partial def el (j : Json) : Except String AstBuilder.El := do
  let a ← j.getArr?
  let attrs ← (← a[1]!.getArr?).toList.mapM fun p => do
    let p ← p.getArr?
    return ((← p[0]!.getStr?), (← p[1]!.getStr?))
  let children ← (← a[3]!.getArr?).toList.mapM el
  return .mk (← a[0]!.getStr?) attrs (← a[2]!.getStr?) children

def pairs (l : List (String × String)) : Json :=
  .arr (l.map fun (k, v) => Json.arr #[.str k, .str v]).toArray

def nats (l : List Nat) : Json := .arr (l.map toJson).toArray

def astJson (a : AstBuilder.Ast) : Json :=
  Json.mkObj [
    ("nodes", .arr (a.nodes.map fun n => Json.arr #[.str n.id, .str n.type, pairs n.fields]).toArray),
    ("edges", .arr (a.edges.map fun e => Json.arr #[.str e.source, .str e.target, .str e.edgeType,
      optJson Json.str e.slot, toJson e.order]).toArray),
    ("roots", .arr (a.roots.map Json.str).toArray)]

def answer (q : Json) : Except String Json := do
  match ← q.getObjValAs? String "fn" with
  | "triggers" =>
    let eds ← (← arr q "eds").mapM (opt Json.getNat?)
    return fires (Triggers.detect (← q.getObjValAs? Nat "thr") eds)
  | "by_playground" =>
    let runs ← (← arr q "runs").mapM fun r => do
      let a ← r.getArr?
      return ((← opt Json.getStr? a[0]!), (← opt Json.getNat? a[1]!))
    return fires (Triggers.byPlayground runs)
  | "inactive" =>
    let last ← opt Json.getInt? (← q.getObjVal? "last")
    let now ← q.getObjValAs? Int "now"
    let fire ← opt (fun f => do
      let a ← f.getArr?
      return ((← a[0]!.getInt?), (← a[1]!.getInt?))) (← q.getObjVal? "fire")
    return match Inactive.detect last now fire, last with
      | some idx, some t => Json.arr #[toJson idx, toJson ((now - t) / 60)]
      | _, _ => .null
  | "rename" =>
    return toJson (Cost.rename Cost.vex (← node (← q.getObjVal? "a")) (← node (← q.getObjVal? "b")))
  | "segment" =>
    let evs ← (← arr q "events").mapM fun r => do
      let a ← r.getArr?
      return ((← ev (← a[0]!.getStr?)), (← opt Json.getInt? a[1]!))
    let (eps, pauses) := Segment.segment evs
    return Json.mkObj [
      ("episodes", .arr (eps.map fun e => Json.arr #[.str (episodeKind e.kind), toJson e.start,
        toJson e.stop, optJson toJson e.startTs, optJson toJson e.stopTs, toJson e.soft]).toArray),
      ("pauses", .arr (pauses.map fun p => Json.arr #[toJson p.after, toJson p.duration,
        .str (match p.kind with | .inactive => "INACTIVE_PAUSE" | .postRun => "POST_RUN_PAUSE")]).toArray)]
  | "ast" =>
    return astJson (AstBuilder.stackBuild AstBuilder.vexGen (← el (← q.getObjVal? "root")))
  | "scoring" =>
    return astJson (ScoringAst.scoringAst (← el (← q.getObjVal? "root")))
  | "split" =>
    let (active, orphaned) := Liveness.split (← el (← q.getObjVal? "root"))
    return Json.arr #[nats active, nats orphaned]
  | fn => throw s!"unknown fn {fn}"

partial def loop (stdin stdout : IO.FS.Stream) : IO Unit := do
  let line ← stdin.getLine
  if line.isEmpty then return
  match Json.parse line >>= answer with
  | .ok j => stdout.putStrLn j.compress
  | .error e => stdout.putStrLn (Json.mkObj [("error", .str e)]).compress
  stdout.flush
  loop stdin stdout

def main : IO Unit := do
  loop (← IO.getStdin) (← IO.getStdout)
