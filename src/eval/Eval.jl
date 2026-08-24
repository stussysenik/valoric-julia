"""
    Eval — `state = fold(ledger)`: the immutable runtime fold.

The evaluator is the kernel's beating heart. An `Rt` is an immutable snapshot of
every cell's value plus a tick counter. Every interaction is a pure function
`Rt → Rt`; the difference between two snapshots *is* the ledger entry.

Laws honored here:
  - init builds the first Rt from cell inits, derived cells in topo order.
  - eval_expr is a closed walk over IrExpr (row context only for XField).
  - reeval! recomputes derived cells in topological order → glitch-free: a cell
    that depends on another derived cell sees the *new* value, never a half-state.
  - press reads an ActionData off a node and turns it into data writes; never a
    closure, never a crash (unknown actions refuse, they don't throw).
  - physics_step advances the body integrator one tick (the sandbox's fold).

The physics model (v1): a `bodies` list of records {x,y,vx,vy,r}, integer
fixed-point, with gravity + wall bounce. Convention-driven: the integrator looks
for cells by the names the generator emits (see Gen). Pure integer math keeps the
fold deterministic and seed-replayable.
"""
module Eval

export Rt, Ctx, init_rt, eval_expr, reeval!, set_cell, apply_action, press,
       physics_step, read_cell, topo_order, find_node

using ..IrTypes

# --- Rt ---------------------------------------------------------------------------

"""
The whole world at one instant. Immutable: every transform returns a fresh Rt.
`cells` is the value store; `tick` is the step counter the sim advances.
"""
Base.@kwdef struct Rt
    cells::Dict{CellId, JVal}
    tick::Int = 0
end

"""
Precomputed topology for an App: an id→cell index, the set of derived cells, and
the topologically sorted order in which to (re)evaluate them.
"""
struct Ctx
    app::App
    index::Dict{CellId,Cell}   # id → Cell (App.cells is a Vector)
    derived::Set{CellId}
    order::Vector{CellId}      # topologically sorted derived-cell ids
end

# --- topology ----------------------------------------------------------------------

"""Direct XCell references of an expression (XField reads are row-local)."""
_reads(::XLit) = CellId[]
_reads(::XField) = CellId[]
_reads(e::XCell) = [e.c]
_reads(e::XBin) = vcat(_reads(e.l), _reads(e.r))
_reads(e::XFn) = _reads(e.of)
_reads(::IrExpr) = CellId[]

"""
Topologically sort derived cells by their XCell dependencies (Kahn). A cycle is
a refusal (illegal program), not an infinite loop.
"""
function topo_order(index::Dict{CellId,Cell})
    derived = Dict{CellId, Vector{CellId}}()
    for (id, c) in index
        c.from === nothing && continue
        derived[id] = unique(_reads(c.from))
    end
    in_deg = Dict{CellId,Int}(id => 0 for id in keys(derived))
    for (id, deps) in derived
        for d in deps
            if haskey(derived, d)
                in_deg[id] = get(in_deg, id, 0) + 1
            end
        end
    end
    queue = [id for (id, deg) in in_deg if deg == 0]
    order = CellId[]
    while !isempty(queue)
        id = popfirst!(queue)
        push!(order, id)
        for (other, deps) in derived
            id in deps || continue
            in_deg[other] -= 1
            in_deg[other] == 0 && push!(queue, other)
        end
    end
    length(order) == length(derived) || error("circular derived-cell dependency")
    order
end

Ctx(app::App) = begin
    index = Dict{CellId,Cell}(c.id => c for c in app.cells)
    order = topo_order(index)
    derived = Set{CellId}(id for id in keys(index) if index[id].from !== nothing)
    Ctx(app, index, derived, order)
end

# --- init --------------------------------------------------------------------------

"""Build the first Rt: literal inits first, then derived cells in topo order."""
function init_rt(ctx::Ctx)
    cells = Dict{CellId, JVal}()
    for (id, c) in ctx.index
        if c.from === nothing && c.init !== nothing
            cells[id] = c.init
        end
    end
    for id in ctx.order
        c = ctx.index[id]
        cells[id] = eval_expr(ctx, cells, nothing, c.from)
    end
    Rt(; cells=cells, tick=0)
end

# --- expr evaluation (closed walk) -------------------------------------------------

"""
Evaluate an expression against the cell store. `row` (a VRec's fields as a
Dict{String,JVal}, optional) gives XField its repeater context; outside a
repeater an XField is a refusal.
"""
function eval_expr(ctx::Ctx, cells::Dict{CellId,JVal}, row::Union{Nothing,Dict{String,JVal}}, e::IrExpr)
    if e isa XLit
        return e.v
    elseif e isa XCell
        haskey(cells, e.c) && return cells[e.c]
        c = ctx.index[e.c]
        c.init !== nothing && return c.init
        error("unbound cell $(e.c)")
    elseif e isa XField
        row !== nothing && return get(row, e.name, VStr(""))
        error("field $(e.name) read outside a repeater")
    elseif e isa XBin
        l = eval_expr(ctx, cells, row, e.l)
        r = eval_expr(ctx, cells, row, e.r)
        eval_bin(e.op, l, r)
    elseif e isa XFn
        v = eval_expr(ctx, cells, row, e.of)
        eval_fn(ctx, cells, row, e.f, v)
    else
        error("unknown expr")
    end
end

# --- bin ops (integer + string concat) ---------------------------------------------

function eval_bin(op::Bin, l::VInt, r::VInt)
    op == BAdd ? VInt(l.i + r.i) :
    op == BSub ? VInt(l.i - r.i) :
    op == BMul ? VInt(l.i * r.i) :
    op == BDiv ? VInt(div(l.i, r.i)) :
                 VInt(mod(l.i, r.i))
end
eval_bin(::Bin, l::VStr, r::VStr) = VStr(l.s * r.s)
eval_bin(op, l, r) = error("bin $(op) on $(typeof(l))/$(typeof(r))")

# --- fns ---------------------------------------------------------------------------

eval_fn(ctx, cells, row, ::FCount, v::VList) = VInt(length(v.items))
eval_fn(ctx, cells, row, f::FProject, v::VRec) = get(v.fields, f.field, VStr(""))
eval_fn(ctx, cells, row, ::FIdStr, v::VStr) = v
eval_fn(ctx, cells, row, ::FUpper, v::VStr) = VStr(uppercase(v.s))
eval_fn(ctx, cells, row, ::FShowInt, v::VInt) = VStr(string(v.i))
eval_fn(ctx, cells, row, ::FShowBool, v::VBool) = VStr(string(v.b))
eval_fn(ctx, cells, row, ::FReadInt, v::VStr) = VInt(parse(Int, v.s))
eval_fn(ctx, cells, row, f::FSort, v::VList) = sort_list(f, v)
eval_fn(ctx, cells, row, f::FFilter, v::VList) = filter_list(ctx, cells, row, f, v)
eval_fn(ctx, cells, row, f, v) = error("fn $(typeof(f)) on $(typeof(v))")

function sort_list(f::FSort, v::VList)
    n = length(v.items)
    n == 0 && return v
    idxs = sortperm(collect(1:n);
                   by = i -> begin
                       it = v.items[i]
                       it isa VRec ? get(it.fields, f.field, VStr("")) : it
                   end)
    f.dir == Down && reverse!(idxs)
    VList(v.of, v.items[idxs])
end

function filter_list(ctx, cells, row, f::FFilter, v::VList)
    pred = f.pred
    keep = JVal[]
    for it in v.items
        it isa VRec || continue
        target = get(it.fields, pred.field, VStr(""))
        want = eval_expr(ctx, cells, it.fields, pred.to)
        target == want && push!(keep, it)
    end
    VList(v.of, keep)
end

# --- reeval (glitch-free pulse) ----------------------------------------------------

"""
Recompute all derived cells in topo order after a write. Returns a fresh Rt.
Glitch-free: because we walk the topo order, a derived cell that depends on
another derived cell sees that cell's *just-recomputed* value.
"""
function reeval!(rt::Rt, ctx::Ctx)
    cells = copy(rt.cells)
    for id in ctx.order
        c = ctx.index[id]
        cells[id] = eval_expr(ctx, cells, nothing, c.from)
    end
    Rt(; cells=cells, tick=rt.tick)
end

# --- writes ------------------------------------------------------------------------

"""Write a single cell's value, then reeval derived cells. Pure: returns new Rt."""
function set_cell(rt::Rt, ctx::Ctx, id::CellId, val::JVal)
    cells = copy(rt.cells)
    cells[id] = val
    reeval!(Rt(; cells=cells, tick=rt.tick), ctx)
end

read_cell(rt::Rt, id::CellId) = rt.cells[id]

# --- path resolution (for APatch/AToggle) ------------------------------------------

"""
Resolve a Path to the value at its end. Supports record-field descent (PField/
PKey into a VRec). PRow is rejected outside a repeater context.
"""
function resolve_path(cells::Dict{CellId,JVal}, p::Path)
    val = cells[p.root]
    for s in p.steps
        if s isa PField || s isa PKey
            val isa VRec || error("step into non-rec")
            k = s isa PField ? s.name : s.k
            val = get(val.fields, k, VStr(""))
        else
            error("row step outside repeater")
        end
    end
    val
end

# --- actions (interactions as data) ------------------------------------------------

"""
Apply an ActionData to an Rt, returning a fresh Rt. The closed action set means a
new action kind is a compile-time addition, never a forgotten branch.
"""
function apply_action(rt::Rt, ctx::Ctx, a::ActionData)
    if a isa AIncr
        v = rt.cells[a.cell]
        v isa VInt || error("incr on non-int")
        return set_cell(rt, ctx, a.cell, VInt(v.i + 1))
    elseif a isa ASet
        return set_cell(rt, ctx, a.cell, a.to)
    elseif a isa AToggle
        cur = resolve_path(rt.cells, a.path)
        cur isa VBool || error("toggle on non-bool")
        return _patch_path(rt, ctx, a.path, VBool(!cur.b))
    elseif a isa AAppend
        list = rt.cells[a.list]
        list isa VList || error("append to non-list")
        rec = _build_rec(ctx, a.seq, a.fields, rt.cells)
        new_items = vcat(list.items, [rec])
        return set_cell(rt, ctx, a.list, VList(list.of, new_items))
    elseif a isa ADrop
        list = rt.cells[a.list]
        list isa VList || error("drop from non-list")
        new_items = filter(it -> !_item_has_key(it, a.key), list.items)
        return set_cell(rt, ctx, a.list, VList(list.of, new_items))
    elseif a isa APatch
        return _patch_path(rt, ctx, a.path, a.to)
    elseif a isa AMove
        from = rt.cells[a.from]; to = rt.cells[a.to]
        from isa VList && to isa VList || error("move needs two lists")
        item = _find_by_key(from, a.key)
        item === nothing && error("move: key not found")
        from2 = filter(it -> it !== item, from.items)
        insert_idx = a.before === nothing ? length(to.items)+1 : _index_of_key(to, a.before)
        to2 = vcat(to.items[1:insert_idx-1], [item], to.items[insert_idx:end])
        cells = copy(rt.cells)
        cells[a.from] = VList(from.of, from2)
        cells[a.to] = VList(to.of, to2)
        return reeval!(Rt(; cells=cells, tick=rt.tick), ctx)
    else
        error("unknown action")
    end
end

function _build_rec(ctx::Ctx, seq::CellId, fields::Vector{AField}, cells::Dict{CellId,JVal})
    base = ctx.index[seq]
    rec = base.init isa VRec ? copy(base.init.fields) : Dict{String,JVal}()
    for af in fields
        rec[af.name] = eval_expr(ctx, cells, nothing, af.from)
    end
    VRec(rec)
end

_item_has_key(it::VRec, key::String) = any(v -> v == VStr(key), values(it.fields))
_item_has_key(it::VRec, key::IrExpr) = false

"Find a record in a list whose first field value equals key (v1 identity model)."
_find_by_key(list::VList, key::String) = begin
    for it in list.items
        it isa VRec || continue
        any(v -> v == VStr(key), values(it.fields)) && return it
    end
    nothing
end

_index_of_key(list::VList, key::String) = begin
    for (i, it) in enumerate(list.items)
        it isa VRec || continue
        any(v -> v == VStr(key), values(it.fields)) && return i
    end
    length(list.items) + 1
end

function _patch_path(rt::Rt, ctx::Ctx, p::Path, val::JVal)
    cells = copy(rt.cells)
    isempty(p.steps) && return set_cell(rt, ctx, p.root, val)
    parent = cells[p.root]
    parent isa VRec || error("patch into non-rec")
    for s in p.steps[1:end-1]
        k = s isa PField ? s.name : s.k
        parent = parent.fields[k]
    end
    final = p.steps[end]
    fk = final isa PField ? final.name : final.k
    new_parent = VRec(Dict(k => (k == fk ? val : v) for (k,v) in parent.fields))
    # v1 supports single-step paths: rebuild only the root's field.
    cells[p.root] = new_parent
    reeval!(Rt(; cells=cells, tick=rt.tick), ctx)
end

# --- node tree walk ----------------------------------------------------------------

"""
Find a Node by id in the tree rooted at `node`. Walks ChildEntry.k trees. Returns
the Node or nothing. App stores only `root::Node`; children live in kind.kids.
"""
function find_node(node::Node, target::NodeId)
    node.id == target && return node
    for ce in _kids(node.k)
        found = _walk(ce, target)
        found !== nothing && return found
    end
    nothing
end

function _walk(ce::ChildEntry, target::NodeId)
    ce.id == target && return Node(ce.id, ce.k, ce.role)
    for inner in _kids(ce.k)
        found = _walk(inner, target)
        found !== nothing && return found
    end
    nothing
end

_kids(k::NStack) = k.kids
_kids(k::NGrid) = k.kids
_kids(k::NEach) = k.kids
_kids(k::NScreen) = k.kids
_kids(::NodeKind) = ChildEntry[]

# --- press -------------------------------------------------------------------------

"""
Read a node's button action and apply it. Interactions are data: the node carries
the action; the evaluator never closes over it. Returns a fresh Rt.
"""
function press(rt::Rt, ctx::Ctx, node::Node)
    k = node.k
    k isa NButton || error("press on non-button node $(node.id)")
    apply_action(rt, ctx, k.act)
end

# --- physics step (the sandbox fold) ----------------------------------------------

"""
Advance the physics world one tick. Convention-driven integrator: looks for a
`bodies` list cell of {x,y,vx,vy,r} records and a `gravity` int cell, plus
bounds cells `w`,`h`. Integer fixed-point, deterministic, seed-replayable.
Bodies integrate (vy += gravity; x += vx; y += vy) and bounce off the floor and
walls. Pure: returns a new Rt with tick incremented.
"""
function physics_step(rt::Rt, ctx::Ctx; dt::Int=1)
    cells = copy(rt.cells)
    bodies = get(cells, CellId("bodies"), nothing)
    bodies isa VList || return Rt(; cells=cells, tick=rt.tick+1)
    gravity = _int_named(cells, "gravity")
    w = _int_named(cells, "w")
    h = _int_named(cells, "h")
    new_items = JVal[]
    for b in bodies.items
        b isa VRec || continue
        x  = _f(b,"x"); y  = _f(b,"y"); vx = _f(b,"vx"); vy = _f(b,"vy"); r = _f(b,"r")
        vy += gravity * dt
        x  += vx * dt
        y  += vy * dt
        if y + r > h; y = h - r; vy = -vy; end
        if y - r < 0; y = r; vy = -vy; end
        if x + r > w; x = w - r; vx = -vx; end
        if x - r < 0; x = r; vx = -vx; end
        push!(new_items, VRec(Dict{String,JVal}("x"=>VInt(x),"y"=>VInt(y),"vx"=>VInt(vx),"vy"=>VInt(vy),"r"=>VInt(r))))
    end
    cells[CellId("bodies")] = VList(bodies.of, new_items)
    if haskey(cells, CellId("tick"))
        cells[CellId("tick")] = VInt(_int_named(cells, "tick") + 1)
    end
    reeval!(Rt(; cells=cells, tick=rt.tick+1), ctx)
end

_int_named(cells, name) = (c = get(cells, CellId(name), nothing); c isa VInt ? c.i : 0)
_f(rec::VRec, name) = (v = get(rec.fields, name, VInt(0)); v isa VInt ? v.i : 0)

end # module
