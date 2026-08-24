"""
    Valoric IR — the closed algebra.

A faithful distillation of the canonical Haxe `kernel.ir.Ir` into Julia's type
system. Haxe enums-with-args become abstract types + concrete `struct`s; the
closed universe of each is the set of its subtypes. Parse-don't-validate: every
constructor enforces its own invariants, so an illegal IR term cannot be built.

Branded newtypes (`NodeId`, `CellId`) carry a charset + length invariant and a
separate namespace, exactly as the reference.
"""
module IrTypes

export NodeId, CellId, Field, RecField, Cell, Node, ChildEntry, EdgeData, App,
       Dir, Cols, SpaceRank, Ty, JVal, Step, Bin, Ord, Pred, IrExpr, Fn, Slot,
       Source, AField, ActionData, NodeKind, Role, Gate, Refusal,
       # type constructors (Ty)
       TInt, TStr, TBool, TList, TRec,
       # value constructors (JVal)
       VInt, VStr, VBool, VList, VRec,
       # step constructors
       PKey, PField, PRow,
       # expression constructors (IrExpr)
       XLit, XCell, XField, XBin, XFn,
       # λ constructors (Fn)
       FIdStr, FUpper, FShowInt, FShowBool, FReadInt, FCount, FProject, FSort, FFilter,
       # source constructors
       SCell, SField,
       # path
       Path,
       # action constructors (ActionData)
       ASet, AToggle, AIncr, AAppend, ADrop, APatch, AMove,
       # node kind constructors (NodeKind)
       NStack, NText, NButton, NInput, NEach, NImg, NGrid, NScreen,
       # flag enum values — Dir
       DH, DV,
       # flag enum values — Cols
       C2, C3, C4, C6,
       # flag enum values — SpaceRank
       Micro, Inline, Within, GroupPad, Between, Sections, Page,
       # flag enum values — Ord
       Up, Down,
       # flag enum values — Bin
       BAdd, BSub, BMul, BDiv, BMod,
       # flag enum values — Slot
       SText, SLabel,
       # flag enum values — Gate
       G1Shape, G2Graph,
       # flag enum values — Role
       RHead, RSub, RBody, RNote, RNav, RItem, RMedia, RVal, RNone,
       # branded id helpers
       mk_node_id, mk_cell_id

# ----------------------------------------------------------------------------
# Branded newtypes — parse-don't-validate at the boundary.
# ----------------------------------------------------------------------------

"""
    NodeId <: AbstractString

`[a-z][a-z0-9-]{0,63}`, unique per tree. A bare string that fails the charset is
refused at construction — it never enters the algebra.
"""
struct NodeId <: AbstractString
    _v::String
    function NodeId(s::String)
        isvalid(s) || error("invalid NodeId: $(repr(s))")
        new(s)
    end
end
Base.convert(::Type{NodeId}, s::String) = NodeId(s)
Base.convert(::Type{String}, n::NodeId) = n._v
Base.ncodeunits(n::NodeId) = ncodeunits(n._v)
Base.codeunit(n::NodeId, i::Integer) = codeunit(n._v, i)
Base.iterate(n::NodeId) = iterate(n._v)
Base.iterate(n::NodeId, i::Integer) = iterate(n._v, i)
Base.isvalid(s::String) = !isnothing(match(r"^[a-z][a-z0-9-]{0,63}$", s))

"""
    CellId <: AbstractString

Same charset, separate namespace, unique per app.
"""
struct CellId <: AbstractString
    _v::String
    function CellId(s::String)
        isvalid(s) || error("invalid CellId: $(repr(s))")
        new(s)
    end
end
Base.convert(::Type{CellId}, s::String) = CellId(s)
Base.convert(::Type{String}, c::CellId) = c._v
Base.ncodeunits(c::CellId) = ncodeunits(c._v)
Base.codeunit(c::CellId, i::Integer) = codeunit(c._v, i)
Base.iterate(c::CellId) = iterate(c._v)
Base.iterate(c::CellId, i::Integer) = iterate(c._v, i)

const mk_node_id = NodeId
const mk_cell_id = CellId

# ----------------------------------------------------------------------------
# Closed flag enums (parse-don't-validate via the constructor).
# ----------------------------------------------------------------------------

@enum Dir::UInt8 begin
    DH = 1   # horizontal
    DV = 2   # vertical
end

@enum Cols::UInt8 begin
    C2 = 2; C3 = 3; C4 = 4; C6 = 6
end

@enum SpaceRank::UInt8 begin
    Micro = 1; Inline = 2; Within = 3; GroupPad = 4
    Between = 5; Sections = 6; Page = 7
end

@enum Ord::UInt8 begin
    Up = 1; Down = 2
end

@enum Bin::UInt8 begin
    BAdd = 1; BSub = 2; BMul = 3; BDiv = 4; BMod = 5
end

@enum Slot::UInt8 begin
    SText = 1; SLabel = 2
end

@enum Gate::UInt8 begin
    G1Shape = 1; G2Graph = 2
end

@enum Role::UInt8 begin
    RHead = 1; RSub = 2; RBody = 3; RNote = 4; RNav = 5
    RItem = 6; RMedia = 7; RVal = 8; RNone = 9
end

# ----------------------------------------------------------------------------
# The payload universe — discriminated unions as abstract type + structs.
# ----------------------------------------------------------------------------

"A scalar-or-composite type. Closed: every `Ty` is one of these."
abstract type Ty end
struct TInt  <: Ty end
struct TStr  <: Ty end
struct TBool <: Ty end
struct TList <: Ty of::Ty end
"A field of a record type: a name and the type it carries."
Base.@kwdef struct RecField
    name::String
    ty::Ty
end
struct TRec <: Ty fields::Vector{RecField} end

"A value. The payload carries its own type, so a mismatched `JVal` is unrepresentable."
abstract type JVal end
struct VInt  <: JVal i::Int end
struct VStr  <: JVal s::String end
struct VBool <: JVal b::Bool end
struct VList <: JVal
    of::Ty
    items::Vector{JVal}
end
struct VRec <: JVal
    fields::Dict{String,JVal}
end

"A path step — identity only (key / field), never a position."
abstract type Step end
struct PKey   <: Step k::String end
struct PField <: Step name::String end
"A row step: names the item the press came from; bound to its key before resolution."
struct PRow  <: Step end

"Forward-declared: the IrExpr structs live just below the Fn block so XFn can
reference Fn. Pred only needs the abstract type in scope for its field annotation."
abstract type IrExpr end

"A predicate: a field tested against an expression."
Base.@kwdef struct Pred
    field::String
    to::IrExpr
end

"The closed λ set. Collection λs carry a payload and have no one-word wire form."
abstract type Fn end
struct FIdStr <: Fn end
struct FUpper <: Fn end
struct FShowInt <: Fn end
struct FShowBool <: Fn end
struct FReadInt <: Fn end
struct FCount <: Fn end
struct FProject <: Fn field::String end
struct FSort <: Fn
    field::String
    dir::Ord
end
struct FFilter <: Fn pred::Pred end

"""
An expression — closed and recursive. A field is legal only where an enclosing
repeater's item exists; pressed outside a repeater it refuses at eval time.
"""
struct XLit <: IrExpr v::JVal end
struct XCell <: IrExpr c::CellId end
struct XField <: IrExpr name::String end
struct XBin <: IrExpr
    op::Bin
    l::IrExpr
    r::IrExpr
end
struct XFn <: IrExpr
    f::Fn
    of::IrExpr
end

"An edge source — a cell read at eval time, or a field of the enclosing row."
abstract type Source end
struct SCell <: Source id::CellId end
struct SField <: Source name::String end

"A built field of an appended record: its name, and where its value comes from."
Base.@kwdef struct AField
    name::String
    from::IrExpr
end

"A path: a root cell plus identity steps."
Base.@kwdef struct Path
    root::CellId
    steps::Vector{Step} = Step[]
end

"An action — the closed set of mutations a button can fire."
abstract type ActionData end
struct ASet <: ActionData
    cell::CellId
    to::JVal
end
struct AToggle <: ActionData path::Path end
struct AIncr <: ActionData cell::CellId end
struct AAppend <: ActionData
    list::CellId
    seq::CellId
    fields::Vector{AField}
end
struct ADrop <: ActionData
    list::CellId
    key::IrExpr
end
struct APatch <: ActionData
    path::Path
    to::JVal
end
struct AMove <: ActionData
    from::CellId
    to::CellId
    key::String
    before::Union{String,Nothing}
end

"What a node is — a closed nine-word domain (NodeKind). Declared here; the
concrete structs follow ChildEntry below, since they reference it (kids)."

abstract type NodeKind end

"A child with stable identity, fractional position, kind, optional role. Defined
before the NodeKind structs because they carry `kids::Vector{ChildEntry}`."
Base.@kwdef struct ChildEntry
    id::NodeId
    pos::String = "0"
    k::NodeKind
    role::Role = RNone
end

struct NStack <: NodeKind
    dir::Dir
    gap::SpaceRank
    kids::Vector{ChildEntry}
end
struct NText <: NodeKind content::String end
struct NButton <: NodeKind
    label::String
    act::ActionData
end
struct NInput <: NodeKind
    cell::CellId
    placeholder::String
end
struct NEach <: NodeKind
    src::CellId
    kids::Vector{ChildEntry}
end
struct NImg <: NodeKind
    src::String
    alt::String
end
struct NGrid <: NodeKind
    cols::Cols
    gap::SpaceRank
    kids::Vector{ChildEntry}
end
struct NScreen <: NodeKind
    at::CellId
    kids::Vector{ChildEntry}
end

"A cell states exactly one origin: an init value, or an expression it derives from."
Base.@kwdef struct Cell
    id::CellId
    ty::Ty
    init::Union{JVal,Nothing} = nothing
    from::Union{IrExpr,Nothing} = nothing
end

"An edge: a source, the λ that projects it, a destination node and slot."
Base.@kwdef struct EdgeData
    src::Source
    fn::Fn
    dst::NodeId
    slot::Slot
end

"A node."
Base.@kwdef struct Node
    id::NodeId
    k::NodeKind
    role::Role = RNone
end

"""
The whole document: schema version, cells, edges, the root node, and an optional
clock cell (time is a value the document names, never a service the runtime owns).
"""
Base.@kwdef struct App
    v::Int = 0
    cells::Vector{Cell} = Cell[]
    edges::Vector{EdgeData} = EdgeData[]
    root::Node
    clock::Union{CellId,Nothing} = nothing
end

"A path-qualified refusal — the only honest answer to a bad program."
Base.@kwdef struct Refusal
    gate::Gate
    path::String
    msg::String
end

end # module
