"""
    Valoric — the substrate.

The Julia distillation of the canonical Valoric kernel: a closed-algebra IR,
byte-stable canonical serialization, a glitch-free fold-based evaluator, an
append-only ledger, a seeded generative algorithm, and an HTTP seam. The IR is
the only source of truth; every other organ is a projection of it.

Modules (each a projection of one grammar):
  IrTypes   — the closed algebra (Ty, JVal, IrExpr, NodeKind, …)
  Canonical — byte-stable canonical JSON
  Ser / Parse — IR ⇄ canonical JSON (gate 1)
  Eval       — state = fold(ledger): init, pulse, press, edit
  Ledger     — append-only events + version DAG
  Gen        — the generative algorithm (seed → .valoric world)
  Store      — SQLite persistence (creations, ledgers)
  Server     — HTTP.jl seam
"""
module Valoric

include("ir/Types.jl")
include("ir/Canonical.jl")
include("ir/Ser.jl")
include("ir/Parse.jl")
include("eval/Eval.jl")
include("ledger/Ledger.jl")
include("gen/Gen.jl")

using .IrTypes
using .Ser
using .Parse
using .Eval
using .Ledger
using .Gen

export App, Node, Cell, NodeKind, JVal, IrExpr, Fn, ActionData, Refusal,
       EdgeData, ChildEntry, Path, Pred, AField, RecField, Gate
export NStack, NText, NButton, NInput, NEach, NImg, NGrid, NScreen
export VInt, VStr, VBool, VList, VRec
export XLit, XCell, XField, XBin, XFn
export TInt, TStr, TBool, TList, TRec
export ASet, AToggle, AIncr, AAppend, ADrop, APatch, AMove
export PKey, PField, PRow
export FIdStr, FUpper, FShowInt, FShowBool, FReadInt, FCount, FProject, FSort, FFilter
export SCell, SField
export NodeId, CellId
# enum values
export DH, DV, C2, C3, C4, C6,
       Micro, Inline, Within, GroupPad, Between, Sections, Page,
       Up, Down, BAdd, BSub, BMul, BDiv, BMod,
       SText, SLabel, G1Shape, G2Graph,
       RHead, RSub, RBody, RNote, RNav, RItem, RMedia, RVal, RNone
export encode_app, parse_app, decode_act, _decode_act
# evaluator
export Rt, Ctx, init_rt, eval_expr, reeval!, set_cell, apply_action, press,
       physics_step, read_cell, topo_order, find_node
# ledger
export LedgerEvent, Version, Creation,
       create_creation, append_event, commit_version, read_events,
       read_rt, rebuild_rt, verify_chain, head_hash, events_head_hash,
       record
# gen
export Seed, World, GenRng, gen_app, seed_from_string, world, emit_emitter,
       gen_int, gen_float, next

end
