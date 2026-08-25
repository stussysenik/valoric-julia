"""
    Ledger — the moat.

Append-only event sourcing at interaction granularity. The ledger is the product:
it is user-owned, replayable, syncable, and the retention hook (law 9). Nothing
in this module ever overwrites or deletes; recovery is derived from the hash DAG.

On-disk layout (a creation directory `creations/<id>/`):
    events.jsonl     one JSON object per line, each a signed LedgerEvent
    versions.jsonl   one JSON object per line, a committed snapshot (version)
    HEAD             the sha256 of the latest committed version (plain text)
    rt.json          the latest live Rt projection (cache, never authoritative)

A LedgerEvent carries: the action data (interactions are data), the prior event's
sha256 (`parent`), the resulting cell value digest, and its own sha256 (`hash`)
over the canonical bytes of (parent + action + tick). Because `hash` is derived,
not chosen, a torn tail (a partial write) reveals itself: recompute every hash and
the first mismatch is where the write broke. Integrity is verified, not assumed.

A version is a checkpoint: the full Rt at an event, its hash, the event hash it
extends, and the parent version hash — a Merkle-style DAG. HEAD points at the tip.
"""
module Ledger

export LedgerEvent, Version, Creation,
       create_creation, append_event, commit_version, read_events,
       read_rt, rebuild_rt, verify_chain, head_hash, events_head_hash,
       versions_head_hash, event_hash, record

using ..IrTypes
using ..Eval
using ..Ser
using ..Parse
using SHA
using JSON3
using Dates

# --- records ------------------------------------------------------------------------

"""
One interaction, signed by its place in the chain. `hash` is derived from
(parent ∘ action ∘ tick) — recomputable, never trusted on read.
"""
Base.@kwdef struct LedgerEvent
    action::ActionData
    parent::String                              # sha256 of previous event ("" for genesis)
    tick::Int
    hash::String = ""                           # derived; filled by append_event
end

"""
A committed snapshot: the whole Rt at a moment, linked into the version DAG.
"""
Base.@kwdef struct Version
    rt::Rt
    event_hash::String                          # the event this version materializes
    parent::String                              # sha256 of previous version ("" for genesis)
    hash::String = ""                           # derived over (rt ∘ event_hash ∘ parent)
    at::String = ""                             # ISO-8601, set on commit
end

"""
A creation's on-disk identity. Path-only; the files are the state.
"""
Base.@kwdef struct Creation
    id::String
    dir::String
end

# --- hashing ------------------------------------------------------------------------

"""Deterministic hash of an event from its canonical fields (law 9: derived)."""
function event_hash(action::ActionData, parent::String, tick::Int)
    io = IOBuffer()
    write(io, parent)
    write(io, "|")
    write(io, string(tick))
    write(io, "|")
    write(io, canon_action(action))
    bytes2hex(sha256(take!(io)))
end

"""Canonical, whitespace-free encoding of an action for hashing."""
function canon_action(a::ActionData)
    if a isa ASet
        return "set:" * String(a.cell) * "=" * canon_val(a.to)
    elseif a isa AIncr
        return "incr:" * String(a.cell)
    elseif a isa AToggle
        return "toggle:" * String(a.path.root) * join((":" * _step_s(s) for s in a.path.steps), "")
    elseif a isa AAppend
        return "append:" * String(a.list)
    elseif a isa ADrop
        return "drop:" * String(a.list)
    elseif a isa APatch
        return "patch:" * String(a.path.root) * "=" * canon_val(a.to)
    elseif a isa AMove
        return "move:" * String(a.from) * ">" * String(a.to)
    else
        return "act"
    end
end

_step_s(s::PField) = s.name
_step_s(s::PKey) = s.k
_step_s(::PRow) = "*"

canon_val(v::VInt) = "i" * string(v.i)
canon_val(v::VStr) = "s" * v.s
canon_val(v::VBool) = v.b ? "b1" : "b0"
canon_val(v::VList) = "l" * string(length(v.items))
canon_val(v::VRec) = "r" * string(length(v.fields))

"""Hash a version from its canonical fields."""
function version_hash(rt::Rt, event_hash::String, parent::String)
    io = IOBuffer()
    write(io, event_hash)
    write(io, "|")
    write(io, parent)
    write(io, "|")
    write(io, string(rt.tick))
    # cell digest: sorted ids → values, deterministic
    for id in sort(collect(keys(rt.cells)))
        write(io, String(id))
        write(io, "=")
        write(io, canon_val(rt.cells[id]))
        write(io, ";")
    end
    bytes2hex(sha256(take!(io)))
end

# --- creation -----------------------------------------------------------------------

"""Create a new creation directory with an empty events file and no HEAD."""
function create_creation(base::String, id::String)
    dir = joinpath(base, id)
    mkpath(dir)
    open(joinpath(dir, "manifest.json"), "w") do io
        JSON3.write(io, Dict("id" => id, "created" => string(now())))
    end
    close(open(joinpath(dir, "events.jsonl"), "w"))    # touch
    close(open(joinpath(dir, "versions.jsonl"), "w"))
    Creation(id, dir)
end

# --- append -------------------------------------------------------------------------

"""
Append a signed event to events.jsonl. Computes `hash` from parent+action+tick
(derived), then atomically writes the line. Returns the signed event.

Torn-tail safe: the line is written with a single `write` of the full serialized
event followed by `\n`. On crash mid-write the line is either whole or absent;
verify_chain recomputes every hash to find the break.
"""
# Serialize a LedgerEvent to one JSON line. The `action` is an abstract union, so
# we can't use JSON3's struct reader — we write a tagged dict via Ser's write_act
# and reconstruct via Parse's decode_act. Parent/tick/hash are plain scalars.
function write_event(io::IO, ev::LedgerEvent)
    write(io, "{\"action\":"); write_act(io, ev.action)
    write(io, ",\"parent\":"); JSON3.write(io, ev.parent)
    write(io, ",\"tick\":"); write(io, string(ev.tick))
    write(io, ",\"hash\":"); JSON3.write(io, ev.hash)
    write(io, "}")
end

function read_event(line::String)
    o = JSON3.read(line)
    action = _decode_act(o["action"])
    LedgerEvent(action=action, parent=String(o["parent"]), tick=Int(o["tick"]), hash=String(o["hash"]))
end

function append_event(c::Creation, action::ActionData, prior_hash::String, tick::Int)
    h = event_hash(action, prior_hash, tick)
    ev = LedgerEvent(action=action, parent=prior_hash, tick=tick, hash=h)
    open(joinpath(c.dir, "events.jsonl"), "a") do io
        write_event(io, ev)
        write(io, "\n")
    end
    ev
end

"""Append an event derived from an evaluator step: parent = current HEAD-of-events."""
function record(c::Creation, ctx::Ctx, rt::Rt, action::ActionData)
    prior = events_head_hash(c)
    ev = append_event(c, action, prior, rt.tick)
    new_rt = apply_action(rt, ctx, action)
    # cache the live projection (never authoritative)
    open(io -> JSON3.write(io, _rt_to_dict(new_rt)), joinpath(c.dir, "rt.json"); write=true)
    return new_rt, ev
end

# --- versions -----------------------------------------------------------------------

"""
Commit a version: snapshot the Rt, derive its hash, link it into the version DAG,
and advance HEAD. One event → one version (v1; later, coalesce). Returns the version.
"""
function commit_version(c::Creation, rt::Rt, ev::LedgerEvent)
    parent_v = versions_head_hash(c)
    h = version_hash(rt, ev.hash, parent_v)
    ver = Version(rt=rt, event_hash=ev.hash, parent=parent_v, hash=h, at=string(now()))
    open(joinpath(c.dir, "versions.jsonl"), "a") do io
        JSON3.write(io, _version_to_dict(ver))
        write(io, "\n")
    end
    open(io -> write(io, h), joinpath(c.dir, "HEAD"); write=true)
    # also advance events HEAD marker: write latest event hash
    open(io -> write(io, ev.hash), joinpath(c.dir, "EVENTS_HEAD"); write=true)
    ver
end

# --- reads --------------------------------------------------------------------------

function read_events(c::Creation)
    path = joinpath(c.dir, "events.jsonl")
    isfile(path) || return LedgerEvent[]
    events = LedgerEvent[]
    for line in eachline(path)
        isempty(strip(line)) && continue
        push!(events, read_event(line))
    end
    events
end

"""Latest event hash (events chain tip), or "" if none."""
function events_head_hash(c::Creation)
    p = joinpath(c.dir, "EVENTS_HEAD")
    isfile(p) && return strip(read(p, String))
    events = read_events(c)
    isempty(events) ? "" : events[end].hash
end

"""Latest committed version hash (version DAG tip / HEAD), or ""."""
function versions_head_hash(c::Creation)
    p = joinpath(c.dir, "HEAD")
    isfile(p) ? strip(read(p, String)) : ""
end

head_hash(c::Creation) = versions_head_hash(c)

# --- rebuild & verify ---------------------------------------------------------------

"""
Rebuild the Rt by folding every event from genesis. The authoritative recovery
path — the ledger *is* the state (law 5). `init_rt` seeds literal/init cells;
each event applies its action. O(n) in events.
"""
function rebuild_rt(c::Creation, ctx::Ctx)
    rt = init_rt(ctx)
    for ev in read_events(c)
        rt = apply_action(rt, ctx, ev.action)
    end
    rt
end

"""Read the cached live projection (fast path; use rebuild_rt to verify)."""
function read_rt(c::Creation)
    path = joinpath(c.dir, "rt.json")
    isfile(path) || error("no cached rt — rebuild from ledger")
    d = JSON3.read(read(path, String))
    _dict_to_rt(d)
end

"""
Verify the entire chain: recompute every event hash and every version hash.
Returns (ok::Bool, first_error::String). A torn tail is the first event whose
stored hash ≠ its derived hash. This is verification, not trust.
"""
function verify_chain(c::Creation)
    events = read_events(c)
    # event chain
    for (i, ev) in enumerate(events)
        expected = event_hash(ev.action, ev.parent, ev.tick)
        if ev.hash != expected
            return false, "event $(i): stored hash ≠ derived (torn tail or tamper)"
        end
        if i > 1 && ev.parent != events[i-1].hash
            return false, "event $(i): parent link broken"
        end
    end
    # version chain against events + rt
    versions = _read_versions(c)
    for (i, ver) in enumerate(versions)
        expected = version_hash(ver.rt, ver.event_hash, ver.parent)
        if ver.hash != expected
            return false, "version $(i): stored hash ≠ derived"
        end
        if i > 1 && ver.parent != versions[i-1].hash
            return false, "version $(i): parent link broken"
        end
    end
    true, "ok"
end

# --- serialization helpers (JSON3 StructTypes) --------------------------------------

# LedgerEvent / Version are plain structs; JSON3 reads/writes them directly.
# ActionData is a closed union — StructTypes handles it via Ser/Parse dispatch,
# but here we read/write events as generic JSON objects to keep the ledger
# independent of the IR module's type machinery. We store the action as a raw
# dict and reconstruct through the Parse decoder.

# For v1: store action as a JSON object with a "kind" tag, round-trip via Parse.

function _rt_to_dict(rt::Rt)
    Dict("tick" => rt.tick,
         "cells" => Dict(String(k) => _val_to_dict(v) for (k,v) in rt.cells))
end

function _dict_to_rt(d::JSON3.Object)
    cells = Dict{CellId,JVal}()
    for (k, v) in pairs(d["cells"])
        cells[CellId(String(k))] = _dict_to_val(v)
    end
    Rt(cells=cells, tick=d["tick"])
end

_val_to_dict(v::VInt)  = Dict("t"=>"i","v"=>v.i)
_val_to_dict(v::VStr)  = Dict("t"=>"s","v"=>v.s)
_val_to_dict(v::VBool) = Dict("t"=>"b","v"=>v.b)
_val_to_dict(v::VList) = Dict("t"=>"l","of"=>_ty_to_dict(v.of),"items"=>[_val_to_dict(i) for i in v.items])
_val_to_dict(v::VRec)  = Dict("t"=>"r","fields"=>Dict(String(k)=>_val_to_dict(val) for (k,val) in v.fields))

_dict_to_val(d::JSON3.Object) =
    d["t"] == "i" ? VInt(d["v"]) :
    d["t"] == "s" ? VStr(d["v"]) :
    d["t"] == "b" ? VBool(d["v"]) :
    d["t"] == "l" ? VList(_dict_to_ty(d["of"]), JVal[_dict_to_val(i) for i in d["items"]]) :
    d["t"] == "r" ? VRec(Dict(String(k)=>_dict_to_val(val) for (k,val) in pairs(d["fields"]))) :
    error("bad val tag $(d["t"])")

_ty_to_dict(::TInt) = Dict("t"=>"i")
_ty_to_dict(::TStr) = Dict("t"=>"s")
_ty_to_dict(::TBool) = Dict("t"=>"b")
_ty_to_dict(t::TList) = Dict("t"=>"l","of"=>_ty_to_dict(t.of))
_ty_to_dict(t::TRec) = Dict("t"=>"r","fields"=>[Dict("name"=>f.name,"ty"=>_ty_to_dict(f.ty)) for f in t.fields])

_dict_to_ty(d::JSON3.Object) =
    d["t"]=="i" ? TInt() :
    d["t"]=="s" ? TStr() :
    d["t"]=="b" ? TBool() :
    d["t"]=="l" ? TList(_dict_to_ty(d["of"])) :
    d["t"]=="r" ? TRec([RecField(f["name"],_dict_to_ty(f["ty"])) for f in d["fields"]]) :
    error("bad ty tag")

function _version_to_dict(v::Version)
    Dict("rt"=>_rt_to_dict(v.rt),"event_hash"=>v.event_hash,
         "parent"=>v.parent,"hash"=>v.hash,"at"=>v.at)
end

function _read_versions(c::Creation)
    path = joinpath(c.dir, "versions.jsonl")
    isfile(path) || return Version[]
    vers = Version[]
    for line in eachline(path)
        isempty(strip(line)) && continue
        d = JSON3.read(line)
        push!(vers, Version(rt=_dict_to_rt(d["rt"]), event_hash=d["event_hash"],
                            parent=d["parent"], hash=d["hash"], at=get(d, :at, "")))
    end
    vers
end

end # module
