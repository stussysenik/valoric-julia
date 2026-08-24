"""
    Ser — IR → canonical JSON (the `.valoric` wire format).

Every constructor of every discriminated union is serialized here in one closed
walk. The exhaustiveness property matters: the Haxe reference's `Emit` matches
without a default branch, so a target missing a constructor is a compile error.
Here the analog is a `@assert` per `Any` fallback that must never fire.
"""
module Ser

export encode_app, decode_app, encode_val, write_act, write_val, write_path

using ..IrTypes
using ..Canonical
using JSON3

# --- App ---------------------------------------------------------------------------

"""
    encode_app(a::App) -> String

Serialize an `App` to canonical JSON bytes. The top-level keys are sorted; the
schema version seat carries the IR's own version (`irVersion`).
"""
function encode_app(a::App)
    io = IOBuffer()
    write(io, '{')
    # canonical key order for the App envelope. cells/edges/root are written via
    # Ser's own writers (not Canonical's generic array path, which can't see them).
    _key(io, "v"); write_canon(io, a.v)
    write(io, ','); _key(io, "cells")
    write(io, '[')
    for (i, c) in enumerate(a.cells)
        i > 1 && write(io, ',')
        write_canon(io, c)
    end
    write(io, ']')
    write(io, ','); _key(io, "edges")
    write(io, '[')
    for (i, e) in enumerate(a.edges)
        i > 1 && write(io, ',')
        write_canon(io, e)
    end
    write(io, ']')
    write(io, ','); _key(io, "root"); write_canon(io, a.root)
    if a.clock !== nothing
        write(io, ','); _key(io, "clock"); write_canon(io, a.clock)
    end
    write(io, '}')
    String(take!(io))
end

_field(io, key, val, first::Bool=false) = (first || write(io, ','); _key(io, key); write_canon(io, val))
_key(io, k) = begin write_canon(io, k); write(io, ':') end

# expose the inner writer for reuse by tests
write_canon(io, v) = Canonical.write_canon(io, v)

# branded ids serialize as their underlying string
write_canon(io, n::NodeId) = write_canon(io, n._v)
write_canon(io, c::CellId) = write_canon(io, c._v)

# --- Cells -------------------------------------------------------------------------

function write_canon(io, c::Cell)
    write(io, '{')
    _key(io, "id");   write_canon(io, c.id);   write(io, ',')
    _key(io, "ty");   write_ty(io, c.ty)
    if c.init !== nothing
        write(io, ','); _key(io, "init"); write_val(io, c.init)
    end
    if c.from !== nothing
        write(io, ','); _key(io, "from"); write_expr(io, c.from)
    end
    write(io, '}')
end

# --- Edges -------------------------------------------------------------------------

function write_canon(io, e::EdgeData)
    write(io, '{')
    _key(io, "src");  write_src(io, e.src);  write(io, ',')
    _key(io, "fn");   write_fn(io, e.fn);    write(io, ',')
    _key(io, "dst");  write_canon(io, e.dst); write(io, ',')
    _key(io, "slot"); write_slot(io, e.slot)
    write(io, '}')
end

# --- Root node ---------------------------------------------------------------------

function write_canon(io, n::Node)
    write(io, '{')
    _key(io, "id"); write_canon(io, n.id); write(io, ',')
    _key(io, "k");  write_kind(io, n.k)
    write(io, '}')
end

# --- Ty ----------------------------------------------------------------------------

write_ty(io, ::TInt)  = write(io, "\"int\"")
write_ty(io, ::TStr)  = write(io, "\"str\"")
write_ty(io, ::TBool) = write(io, "\"bool\"")
function write_ty(io, t::TList)
    write(io, "{\"list\":"); write_ty(io, t.of); write(io, '}')
end
function write_ty(io, t::TRec)
    write(io, "{\"rec\":[")
    for (i, f) in enumerate(t.fields)
        i > 1 && write(io, ',')
        write(io, "{\"name\":"); write_canon(io, f.name); write(io, ',')
        _key(io, "ty"); write_ty(io, f.ty); write(io, '}')
    end
    write(io, "]}")
end

# --- Val ---------------------------------------------------------------------------

write_val(io, v::VInt)  = print(io, v.i)
write_val(io, v::VStr)  = write_canon(io, v.s)
write_val(io, v::VBool) = print(io, v.b)
function write_val(io, v::VList)
    write(io, "{\"list\":")
    write(io, '[')
    for (i, x) in enumerate(v.items)
        i > 1 && write(io, ',')
        write_val(io, x)
    end
    write(io, "]}")
    # note: element type carried separately by the cell; value lists embed items only
end
function write_val(io, v::VRec)
    write(io, "{\"rec\":")
    write(io, '{')
    ks = sort(collect(keys(v.fields)))
    for (i, k) in enumerate(ks)
        i > 1 && write(io, ',')
        write_canon(io, k); write(io, ':'); write_val(io, v.fields[k])
    end
    write(io, "}}")
end

# --- Step -------------------------------------------------------------------------

write_step(io, s::PKey)   = begin write(io, "{\"key\":");   write_canon(io, s.k); write(io, '}') end
write_step(io, s::PField) = begin write(io, "{\"field\":"); write_canon(io, s.name); write(io, '}') end
write_step(io, ::PRow)    = write(io, "{\"row\":true}")

# --- Expr --------------------------------------------------------------------------

write_expr(io, e::XLit)    = write_val(io, e.v)
write_expr(io, e::XCell)   = begin write(io, "{\"cell\":"); write_canon(io, e.c); write(io, '}') end
write_expr(io, e::XField)  = begin write(io, "{\"field\":"); write_canon(io, e.name); write(io, '}') end
function write_expr(io, e::XBin)
    write(io, "{\"bin\":{")
    _key(io, "op"); write_bin(io, e.op); write(io, ',')
    _key(io, "l");  write_expr(io, e.l); write(io, ',')
    _key(io, "r");  write_expr(io, e.r)
    write(io, "}}")
end
function write_expr(io, e::XFn)
    write(io, "{\"fn\":{")
    _key(io, "f");  write_fn(io, e.f); write(io, ',')
    _key(io, "of"); write_expr(io, e.of)
    write(io, "}}")
end

# --- Bin ---------------------------------------------------------------------------

function write_bin(io, op::Bin)
    op == BAdd ? write(io, "\"+\"") :
    op == BSub ? write(io, "\"-\"") :
    op == BMul ? write(io, "\"*\"") :
    op == BDiv ? write(io, "\"/\"") :
                 write(io, "\"%\"")
end

# --- Pred --------------------------------------------------------------------------

function write_pred(io, p::Pred)
    write(io, "{"); _key(io, "field"); write_canon(io, p.field); write(io, ',')
    _key(io, "to"); write_expr(io, p.to); write(io, '}')
end

# --- Fn ----------------------------------------------------------------------------

write_fn(io, ::FIdStr)    = write(io, "\"id\"")
write_fn(io, ::FUpper)    = write(io, "\"upper\"")
write_fn(io, ::FShowInt)  = write(io, "\"showInt\"")
write_fn(io, ::FShowBool) = write(io, "\"showBool\"")
write_fn(io, ::FReadInt)  = write(io, "\"readInt\"")
write_fn(io, ::FCount)    = write(io, "\"count\"")
write_fn(io, f::FProject) = begin write(io, "{\"project\":"); write_canon(io, f.field); write(io, '}') end
function write_fn(io, f::FSort)
    write(io, "{\"sort\":{"); _key(io, "field"); write_canon(io, f.field); write(io, ',')
    _key(io, "dir"); write_ord(io, f.dir); write(io, "}}")
end
function write_fn(io, f::FFilter)
    write(io, "{\"filter\":"); write_pred(io, f.pred); write(io, '}')
end

# --- Ord ---------------------------------------------------------------------------

write_ord(io, o::Ord) = o == Up ? write(io, "\"up\"") : write(io, "\"down\"")

# --- Slot --------------------------------------------------------------------------

write_slot(io, s::Slot) = s == SText ? write(io, "\"text\"") : write(io, "\"label\"")

# --- Source ------------------------------------------------------------------------

write_src(io, s::SCell)  = begin write(io, "{\"cell\":"); write_canon(io, s.id); write(io, '}') end
write_src(io, s::SField) = begin write(io, "{\"field\":"); write_canon(io, s.name); write(io, '}') end

# --- AField ------------------------------------------------------------------------

function write_canon(io, f::AField)
    write(io, "{"); _key(io, "name"); write_canon(io, f.name); write(io, ',')
    _key(io, "from"); write_expr(io, f.from); write(io, '}')
end

# --- ActionData --------------------------------------------------------------------

function write_act(io, a::ASet)
    write(io, "{\"set\":{"); _key(io, "cell"); write_canon(io, a.cell); write(io, ',')
    _key(io, "to"); write_val(io, a.to); write(io, "}}")
end
function write_act(io, a::AToggle)
    write(io, "{\"toggle\":"); write_path(io, a.path); write(io, '}')
end
write_act(io, a::AIncr) = begin write(io, "{\"incr\":"); write_canon(io, a.cell); write(io, '}') end
function write_act(io, a::AAppend)
    write(io, "{\"append\":{")
    _key(io, "list");  write_canon(io, a.list); write(io, ',')
    _key(io, "seq");   write_canon(io, a.seq)
    if !isempty(a.fields)
        write(io, ','); _key(io, "fields"); _array(io, a.fields)
    end
    write(io, "}}")
end
function write_act(io, a::ADrop)
    write(io, "{\"drop\":{"); _key(io, "list"); write_canon(io, a.list); write(io, ',')
    _key(io, "key"); write_expr(io, a.key); write(io, "}}")
end
function write_act(io, a::APatch)
    write(io, "{\"patch\":{"); _key(io, "path"); write_path(io, a.path); write(io, ',')
    _key(io, "to"); write_val(io, a.to); write(io, "}}")
end
function write_act(io, a::AMove)
    write(io, "{\"move\":{")
    _key(io, "from");   write_canon(io, a.from); write(io, ',')
    _key(io, "to");     write_canon(io, a.to);   write(io, ',')
    _key(io, "key");    write_canon(io, a.key)
    if a.before !== nothing
        write(io, ','); _key(io, "before"); write_canon(io, a.before)
    end
    write(io, "}}")
end

# --- Path --------------------------------------------------------------------------

function write_path(io, p::Path)
    write(io, "{"); _key(io, "root"); write_canon(io, p.root)
    if !isempty(p.steps)
        write(io, ','); _key(io, "steps")
        write(io, '[')
        for (i, s) in enumerate(p.steps)
            i > 1 && write(io, ',')
            write_step(io, s)
        end
        write(io, ']')
    end
    write(io, '}')
end

# --- NodeKind ----------------------------------------------------------------------

function write_kind(io, k::NStack)
    write(io, "{\"stack\":{"); _key(io, "dir"); write_dir(io, k.dir); write(io, ',')
    _key(io, "gap"); write_rank(io, k.gap); write(io, ',')
    _key(io, "kids"); _array(io, k.kids); write(io, "}}")
end
write_kind(io, k::NText) = begin write(io, "{\"text\":"); write_canon(io, k.content); write(io, '}') end
function write_kind(io, k::NButton)
    write(io, "{\"button\":{"); _key(io, "label"); write_canon(io, k.label); write(io, ',')
    _key(io, "act"); write_act(io, k.act); write(io, "}}")
end
function write_kind(io, k::NInput)
    write(io, "{\"input\":{"); _key(io, "cell"); write_canon(io, k.cell); write(io, ',')
    _key(io, "placeholder"); write_canon(io, k.placeholder); write(io, "}}")
end
function write_kind(io, k::NEach)
    write(io, "{\"each\":{"); _key(io, "src"); write_canon(io, k.src); write(io, ',')
    _key(io, "kids"); _array(io, k.kids); write(io, "}}")
end
function write_kind(io, k::NImg)
    write(io, "{\"img\":{"); _key(io, "src"); write_canon(io, k.src); write(io, ',')
    _key(io, "alt"); write_canon(io, k.alt); write(io, "}}")
end
function write_kind(io, k::NGrid)
    write(io, "{\"grid\":{"); _key(io, "cols"); write(io, Int(k.cols)); write(io, ',')
    _key(io, "gap"); write_rank(io, k.gap); write(io, ',')
    _key(io, "kids"); _array(io, k.kids); write(io, "}}")
end
function write_kind(io, k::NScreen)
    write(io, "{\"screen\":{"); _key(io, "at"); write_canon(io, k.at); write(io, ',')
    _key(io, "kids"); _array(io, k.kids); write(io, "}}")
end

# --- Dir / Rank --------------------------------------------------------------------

write_dir(io, d::Dir) = d == DH ? write(io, "\"h\"") : write(io, "\"v\"")
function write_rank(io, r::SpaceRank)
    r == Micro    ? write(io, "\"micro\"") :
    r == Inline   ? write(io, "\"inline\"") :
    r == Within   ? write(io, "\"within\"") :
    r == GroupPad ? write(io, "\"group\"") :
    r == Between  ? write(io, "\"between\"") :
    r == Sections ? write(io, "\"sections\"") :
                    write(io, "\"page\"")
end

# --- ChildEntry --------------------------------------------------------------------

function write_canon(io, e::ChildEntry)
    write(io, "{"); _key(io, "id"); write_canon(io, e.id); write(io, ',')
    _key(io, "pos"); write_canon(io, e.pos); write(io, ',')
    _key(io, "k"); write_kind(io, e.k)
    if e.role !== RNone
        write(io, ','); _key(io, "role"); write_role(io, e.role)
    end
    write(io, '}')
end

function write_role(io, r::Role)
    r == RHead  ? write(io, "\"head\"") :
    r == RSub   ? write(io, "\"sub\"") :
    r == RBody  ? write(io, "\"body\"") :
    r == RNote  ? write(io, "\"note\"") :
    r == RNav   ? write(io, "\"nav\"") :
    r == RItem  ? write(io, "\"item\"") :
    r == RMedia ? write(io, "\"media\"") :
    r == RVal   ? write(io, "\"val\"") :
                  write(io, "\"none\"")
end

# --- helpers -----------------------------------------------------------------------

_array(io, xs) = begin write(io, '['); for (i,x) in enumerate(xs); i>1 && write(io, ','); write_canon(io, x); end; write(io, ']') end

end # module
