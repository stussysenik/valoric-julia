"""
    Gen — the generative algorithm (the sellable core).

A seed → a `.valoric` physics world (an `App`). This is the product: a
deterministic, seed-replayable procedural generator whose output *is* the IR. The
LLM (or a human) proposes a seed; the grammar disposes — the generator can only
emit legal IR, so a failed generation cannot exist and cannot be billed.

Design:
  - A `Seed` is a 32-bit integer. Everything derives from it. Same seed → same
    world, byte-for-byte (replayable, verifiable, shareable).
  - A tiny deterministic PRNG (splitmix64) so generation is pure and portable —
    no task-global RNG state, no dependence on Julia's RNG version.
  - A `World` parameterizes the sim: body count, gravity, bounds, emitter style,
    palette seed. A seed folds into a World via hashing.
  - The emitted App names cells with the conventions the Evaluator's integrator
    reads: `bodies`, `gravity`, `w`, `h`, `tick`. Gen and Eval are a contract.
  - The scene graph (root NScreen/NStack) is the GUI the frontend projects; it
    wires the 7 Cmd-key commands to the buttons a user actually sees.

Gen is the emitter. Every world it emits is an ownable block.
"""
module Gen

export Seed, World, GenRng, gen_app, seed_from_string, world, emit_emitter

using ..IrTypes
using ..Eval

# --- seed & rng ----------------------------------------------------------------------

"""A deterministic seed. Same seed → same world, always."""
struct Seed
    v::UInt32
end

"""Fold an arbitrary string into a seed (djb2 × splitmix) so a user's phrase works."""
function seed_from_string(s::String)
    h = UInt32(5381)
    for b in codeunits(s)
        h = UInt32(33) * h ⊻ UInt32(b)
    end
    h = h ⊻ UInt32(h >> 16); h = h * UInt32(0x45d9f3b)
    h = h ⊻ UInt32(h >> 16); h = h * UInt32(0x45d9f3b)
    h = h ⊻ UInt32(h >> 16)
    Seed(h)
end

"""
A generation RNG: splitmix64 over a 64-bit state. Pure, deterministic, no global
state. `next(rng)` returns a new RNG (immutable fold, matching the kernel style).
"""
struct GenRng
    s::UInt64
end

GenRng(seed::Seed) = GenRng(UInt64(seed.v) | (UInt32(0x9e3779b9) << 32))

"""Next random UInt64 and the advanced RNG."""
function next(r::GenRng)
    s = GenRng(r.s + UInt64(0x9e3779b97f4a7c15))
    z = s.s
    z = (z ⊻ (z >> 30)) * UInt64(0xbf58476d1ce4e5b9)
    z = (z ⊻ (z >> 27)) * UInt64(0x94d049bb133111eb)
    z = z ⊻ (z >> 31)
    z, s
end

"""Random UInt32 in [0, 2^32)."""
function gen_u32(r::GenRng)
    v, r2 = next(r)
    (UInt32(v >> 32), r2)
end

"""Random Int in [lo, hi]."""
function gen_int(r::GenRng, lo::Int, hi::Int)
    hi <= lo && return lo, r
    span = UInt64(hi - lo + 1)
    v, r2 = next(r)
    (lo + Int(v % span), r2)
end

"""Random Float64 in [0, 1)."""
function gen_float(r::GenRng)
    v, r2 = next(r)
    (Float64(v >> 11) * 0x1p-53, r2)
end

# --- world -------------------------------------------------------------------------

"""
The parameter surface a seed folds into. `kind` selects the emitter archetype; the
rest are the sim's physical + aesthetic parameters. All are integers (canon law:
integers only).
"""
@kwdef struct World
    kind::Int = 0           # 0 fountain, 1 rain, 2 orbit, 3 burst, 4 fall, 5 swarm
    bodies::Int = 50
    gravity::Int = 1
    w::Int = 800
    h::Int = 600
    vx_range::Int = 3
    vy_range::Int = 2
    r_min::Int = 4
    r_max::Int = 12
    hue::Int = 0            # palette seed (crayon accent index)
end

"""Deterministically fold a Seed into a World."""
function world(seed::Seed)
    r = GenRng(seed)
    k, r = gen_int(r, 0, 5)
    n, r = gen_int(r, 20, 200)
    g, r = gen_int(r, 0, 3)
    w, r = gen_int(r, 600, 1200)
    h, r = gen_int(r, 400, 800)
    vx, r = gen_int(r, 1, 6)
    vy, r = gen_int(r, 1, 4)
    rmin, r = gen_int(r, 2, 6)
    rmax, r = gen_int(r, rmax_min(rmin), 20)
    hue, _ = gen_int(r, 0, 360)
    World(kind=k, bodies=n, gravity=g, w=w, h=h, vx_range=vx, vy_range=vy,
          r_min=rmin, r_max=rmax, hue=hue)
end

rmax_min(lo) = max(lo + 2, lo)  # rmax ≥ rmin, with headroom

# --- body generation ---------------------------------------------------------------

"The record type of a body cell: {x,y,vx,vy,r}."
body_ty() = TRec([RecField("x",TInt()),RecField("y",TInt()),RecField("vx",TInt()),
                  RecField("vy",TInt()),RecField("r",TInt())])

"""Generate one body's initial value from the RNG, shaped by World.kind."""
function gen_body(r::GenRng, w::World)
    x,  r = gen_int(r, 50, max(51, w.w - 50))
    y,  r = begin
        if w.kind == 1; gen_int(r, 0, 50)      # rain: top
        elseif w.kind == 4; gen_int(r, 0, 30)  # fall: top
        else gen_int(r, 50, max(51, w.h ÷ 2)) end
    end
    vx, r = gen_int(r, -w.vx_range, w.vx_range)
    vy, r = begin
        v, r2 = gen_int(r, -w.vy_range, w.vy_range)
        if w.kind == 1 || w.kind == 4; (max(1, abs(v)), r2) else (v, r2) end
    end
    rad, r = gen_int(r, w.r_min, max(w.r_min, w.r_max))
    VRec(Dict{String,JVal}("x"=>VInt(x),"y"=>VInt(y),"vx"=>VInt(vx),"vy"=>VInt(vy),"r"=>VInt(rad))), r
end

"""Generate the full bodies list value for a world."""
function gen_bodies(r::GenRng, w::World)
    items = JVal[]
    r2 = r
    for _ in 1:w.bodies
        item, r2 = gen_body(r2, w)
        push!(items, item)
    end
    VList(body_ty(), items), r2
end

# --- app assembly ------------------------------------------------------------------

"""
Generate the complete `.valoric` App for a seed. This is the product: a runnable,
replayable physics world expressed entirely as IR. Cell names follow the contract
the Evaluator's integrator reads (`bodies`, `gravity`, `w`, `h`, `tick`).
"""
function gen_app(seed::Seed)
    w = world(seed)
    r = GenRng(Seed(UInt32(w.hue) ⊻ seed.v))   # bodies RNG is a derived seed
    bodies_val, _ = gen_bodies(r, w)

    RT = body_ty()
    cells = Cell[
        Cell(id=CellId("gravity"), ty=TInt(), init=VInt(w.gravity)),
        Cell(id=CellId("w"), ty=TInt(), init=VInt(w.w)),
        Cell(id=CellId("h"), ty=TInt(), init=VInt(w.h)),
        Cell(id=CellId("tick"), ty=TInt(), init=VInt(0)),
        Cell(id=CellId("bodies"), ty=TList(RT), init=bodies_val),
        # derived: body count (FCount) — exercises the glitch-free pulse
        Cell(id=CellId("nb"), ty=TInt(), from=XFn(FCount(), XCell(CellId("bodies")))),
        # derived: gravity × 2 (XBin BMul) — exercises derived-on-derived
        Cell(id=CellId("g2"), ty=TInt(), from=XBin(BMul, XCell(CellId("gravity")), XLit(VInt(2)))),
    ]

    # --- scene graph: the GUI the frontend projects. Wires Cmd-key commands. ---
    # buttons map to the command grammar (Cmd+1..6). Each is a data action.
    btn_incr  = NodeId("b-incr")
    btn_pause = NodeId("b-pause")
    btn_step  = NodeId("b-step")
    btn_clear = NodeId("b-clear")
    btn_seed  = NodeId("b-seed")
    btn_own   = NodeId("b-own")

    # gravity+ (Cmd+1 family) and gravity toggle (Cmd+2 family: pause flips a flag)
    kids = ChildEntry[
        ChildEntry(id=btn_incr,  pos="0", k=NButton("gravity+", AIncr(CellId("gravity")))),
        ChildEntry(id=btn_pause, pos="1", k=NButton("pause", AToggle(Path(root=CellId("gravity"))))),
        ChildEntry(id=btn_step,  pos="2", k=NButton("step", AIncr(CellId("tick")))),
        ChildEntry(id=btn_clear, pos="3", k=NButton("clear", ASet(CellId("bodies"), VList(TInt(), JVal[])))),
        ChildEntry(id=btn_seed,  pos="4", k=NButton("reroll", AIncr(CellId("tick")))),
        ChildEntry(id=btn_own,   pos="5", k=NButton("own block", AIncr(CellId("nb")))),
    ]

    root = Node(id=NodeId("root"), k=NStack(DH, Within, kids))
    App(v=1, cells=cells, edges=EdgeData[], root=root, clock=CellId("tick"))
end

"""
Emit an `App` plus its originating `World` — the emitter's full output. The World
is metadata (parameters, palette) the frontend renders as the block's caption and
the crayon accent; the App is the runnable world.
"""
function emit_emitter(seed::Seed)
    w = world(seed)
    app = gen_app(seed)
    app, w
end

end # module
