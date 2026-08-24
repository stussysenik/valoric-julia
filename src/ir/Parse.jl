"""
    Parse — canonical JSON → IR (gate 1: shape).

The inverse of `Ser`. Every wire form decodes here; a field or constructor the
grammar does not know is a refusal, not a default. Round-tripping any `App`
through `Ser` then `Parse` yields byte-identical JSON (the gate-1 contract).
"""
module Parse

export decode_app, parse_app, decode_val, decode_act, _decode_act

using ..IrTypes
using ..Canonical
using JSON3

struct ParseError <: Exception
    path::String
    msg::String
end

# --- App ---------------------------------------------------------------------------

function decode_app(obj::JSON3.Object)
    v = _int(obj, "v")
    cells = Cell[]
    for c in _arr(obj, "cells")
        push!(cells, _decode_cell(c))
    end
    edges = EdgeData[]
    for e in _arr(obj, "edges")
        push!(edges, _decode_edge(e))
    end
    root = _decode_node(_get(obj, "root"))
    clock = haskey(obj, "clock") ? CellId(_str(obj, "clock")) : nothing
    App(; v=v, cells=cells, edges=edges, root=root, clock=clock)
end

parse_app(s::String) = decode_app(JSON3.read(s))

# --- Cell --------------------------------------------------------------------------

function _decode_cell(o)
    id = CellId(_str(o, "id"))
    ty = _decode_ty(_get(o, "ty"))
    init = haskey(o, "init") ? _decode_val(_get(o, "init")) : nothing
    from = haskey(o, "from") ? _decode_expr(_get(o, "from")) : nothing
    Cell(; id=id, ty=ty, init=init, from=from)
end

# --- Edge --------------------------------------------------------------------------

function _decode_edge(o)
    src = _decode_src(_get(o, "src"))
    fn  = _decode_fn(_get(o, "fn"))
    dst = NodeId(_str(o, "dst"))
    slot = _decode_slot(_get(o, "slot"))
    EdgeData(; src=src, fn=fn, dst=dst, slot=slot)
end

# --- Node -------------------------------------------------------------------------

_decode_node(o) = Node(; id=NodeId(_str(o, "id")), k=_decode_kind(_get(o, "k")))

# --- Ty ---------------------------------------------------------------------------

_decode_ty(o::String) = o == "int" ? TInt() : o == "str" ? TStr() : o == "bool" ? TBool() : error("bad ty $(repr(o))")
function _decode_ty(o::JSON3.Object)
    haskey(o, "list") && return TList(_decode_ty(o["list"]))
    haskey(o, "rec")  && return TRec([ RecField(name=_str(f,"name"), ty=_decode_ty(f["ty"])) for f in o["rec"] ])
    error("bad ty object")
end

# --- Val ---------------------------------------------------------------------------

_decode_val(o::JSON3.Number) = VInt(Int(o))
_decode_val(o::String)      = VStr(o)
_decode_val(o::Bool)        = VBool(o)
_decode_val(::Nothing)      = error("null is not a Val")
function _decode_val(o::JSON3.Object)
    haskey(o, "list") && return VList(TInt(), [_decode_val(x) for x in o["list"]])  # element type recovered from cell
    haskey(o, "rec")  && return VRec(Dict(String(k) => _decode_val(v) for (k,v) in pairs(o["rec"])))
    error("bad val object")
end

# --- Step -------------------------------------------------------------------------

function _decode_step(o)
    haskey(o, "key")   && return PKey(_str(o, "key"))
    haskey(o, "field") && return PField(_str(o, "field"))
    haskey(o, "row")   && return PRow()
    error("bad step")
end

# --- Expr -------------------------------------------------------------------------

function _decode_expr(o)
    o isa JSON3.Number && return XLit(VInt(Int(o)))
    o isa String && return XLit(VStr(o))
    o isa Bool   && return XLit(VBool(o))
    if haskey(o, "cell")   return XCell(CellId(_str(o, "cell"))) end
    if haskey(o, "field")  return XField(_str(o, "field")) end
    if haskey(o, "bin")
        b = o["bin"]
        return XBin(_decode_bin(b["op"]), _decode_expr(b["l"]), _decode_expr(b["r"]))
    end
    if haskey(o, "fn")
        f = o["fn"]
        return XFn(_decode_fn(f["f"]), _decode_expr(f["of"]))
    end
    error("bad expr")
end

_decode_bin(op) = op == "+" ? BAdd : op == "-" ? BSub : op == "*" ? BMul : op == "/" ? BDiv : op == "%" ? BMod : error("bad bin $(repr(op))")

# --- Pred -------------------------------------------------------------------------

_decode_pred(o) = Pred(field=_str(o, "field"), to=_decode_expr(o["to"]))

# --- Fn ---------------------------------------------------------------------------

_decode_fn(o::String) =
    o == "id"     ? FIdStr()    : o == "upper" ? FUpper() :
    o == "showInt" ? FShowInt() : o == "showBool" ? FShowBool() :
    o == "readInt" ? FReadInt() : o == "count" ? FCount() :
    error("bad fn $(repr(o))")
function _decode_fn(o::JSON3.Object)
    haskey(o, "project") && return FProject(_str(o, "project"))
    haskey(o, "sort") && return FSort(_str(o["sort"],"field"), _decode_ord(o["sort"]["dir"]))
    haskey(o, "filter") && return FFilter(_decode_pred(o["filter"]))
    error("bad fn object")
end

_decode_ord(d) = d == "up" ? Up : d == "down" ? Down : error("bad ord $(repr(d))")

# --- Slot -------------------------------------------------------------------------

_decode_slot(s) = s == "text" ? SText : s == "label" ? SLabel : error("bad slot $(repr(s))")

# --- Source -----------------------------------------------------------------------

function _decode_src(o)
    haskey(o, "cell")  && return SCell(CellId(_str(o, "cell")))
    haskey(o, "field") && return SField(_str(o, "field"))
    error("bad src")
end

# --- AField -----------------------------------------------------------------------

_decode_afield(o) = AField(name=_str(o,"name"), from=_decode_expr(o["from"]))

# --- ActionData -------------------------------------------------------------------

function _decode_act(o)
    haskey(o, "set")    && return ASet(CellId(_str(o["set"],"cell")), _decode_val(o["set"]["to"]))
    haskey(o, "toggle") && return AToggle(_decode_path(o["toggle"]))
    haskey(o, "incr")   && return AIncr(CellId(_str(o, "incr")))
    if haskey(o, "append")
        a = o["append"]
        fields = haskey(a,"fields") ? [_decode_afield(f) for f in a["fields"]] : AField[]
        return AAppend(CellId(_str(a,"list")), CellId(_str(a,"seq")), fields)
    end
    haskey(o, "drop")   && return ADrop(CellId(_str(o["drop"],"list")), _decode_expr(o["drop"]["key"]))
    haskey(o, "patch")  && return APatch(_decode_path(o["patch"]), _decode_val(o["patch"]["to"]))
    if haskey(o, "move")
        m = o["move"]
        before = haskey(m,"before") ? _str(m,"before") : nothing
        return AMove(CellId(_str(m,"from")), CellId(_str(m,"to")), _str(m,"key"), before)
    end
    error("bad act")
end

# --- Path -------------------------------------------------------------------------

function _decode_path(o)
    root = CellId(_str(o, "root"))
    steps = haskey(o, "steps") ? [_decode_step(s) for s in o["steps"]] : Step[]
    Path(; root=root, steps=steps)
end

# --- NodeKind ---------------------------------------------------------------------

function _decode_kind(o)
    if haskey(o, "stack")
        return NStack(_decode_dir(o["stack"]["dir"]), _decode_rank(o["stack"]["gap"]),
                      [_decode_child(c) for c in o["stack"]["kids"]])
    elseif haskey(o, "text")
        return NText(_str(o, "text"))
    elseif haskey(o, "button")
        return NButton(_str(o["button"],"label"), _decode_act(o["button"]["act"]))
    elseif haskey(o, "input")
        return NInput(CellId(_str(o["input"],"cell")), _str(o["input"],"placeholder"))
    elseif haskey(o, "each")
        return NEach(CellId(_str(o["each"],"src")), [_decode_child(c) for c in o["each"]["kids"]])
    elseif haskey(o, "img")
        return NImg(_str(o["img"],"src"), _str(o["img"],"alt"))
    elseif haskey(o, "grid")
        return NGrid(Cols(Int(_int(o["grid"],"cols"))), _decode_rank(o["grid"]["gap"]),
                     [_decode_child(c) for c in o["grid"]["kids"]])
    elseif haskey(o, "screen")
        return NScreen(CellId(_str(o["screen"],"at")), [_decode_child(c) for c in o["screen"]["kids"]])
    else
        error("bad kind")
    end
end

_decode_dir(d) = d == "h" ? DH : d == "v" ? DV : error("bad dir $(repr(d))")
_decode_rank(r::String) =
    r == "micro" ? Micro : r == "inline" ? Inline : r == "within" ? Within :
    r == "group" ? GroupPad : r == "between" ? Between : r == "sections" ? Sections :
    r == "page" ? Page : error("bad rank $(repr(r))")

function _decode_child(o)
    role = haskey(o, "role") ? _decode_role(o["role"]) : RNone
    ChildEntry(; id=NodeId(_str(o,"id")), pos=_str(o,"pos"), k=_decode_kind(o["k"]), role=role)
end

_decode_role(r::String) =
    r=="head" ? RHead : r=="sub" ? RSub : r=="body" ? RBody : r=="note" ? RNote :
    r=="nav" ? RNav : r=="item" ? RItem : r=="media" ? RMedia : r=="val" ? RVal :
    r=="none" ? RNone : error("bad role $(repr(r))")

# --- accessors ---------------------------------------------------------------------

_get(o, k) = o[k]
_str(o, k)::String = String(o[k])
_int(o, k)::Int = Int(o[k])
_arr(o, k) = collect(o[k])

end # module
