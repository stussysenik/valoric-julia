# Valoric.jl — Working Agreement

**Valoric is a compiler, not a generator.** Julia is the kernel and the
"modern Lisp" image: one typed IR, many projections, `state = fold(ledger)`.
The LLM (and the generative algorithm) *propose*; the grammar *disposes*. A
failed generation cannot exist and cannot be billed.

This distillation ships one product: a **procedural physics sandbox** — a
generative toy where a seed → a `.valoric` IR world → a 60fps canvas sim.
Built levelsio-style (sell the generative output). Design language: **iA ×
Dieter Rams × Scandinavian** (the arkUI standard) — achromatic, typographic,
"less, but better," generous whitespace, one accent (the crayon) marking state
only. API-first.

## Structure & vision (minimal kernel now, long-term architecture)

The build order follows the lean-startup vertical slice: ship the smallest
surface that proves the loop (seed → `.valoric` IR → 60fps sim), validate it,
then widen. But the module boundaries are the permanent skeleton — each is a
seam that grows independently, the way serious projects are structured:

```
ir/        the closed algebra (never gains a feature, only laws)
  Types · Canonical · Ser · Parse
eval/      state = fold(ledger): the immutable fold, glitch-free pulse
ledger/    append-only events + SHA-256 version DAG
gen/       the generative algorithm (seed → world) — the sellable core
store/      SQLite: creations, ledgers, versions
server/    HTTP.jl seam: .valoric serving, REST, projection endpoints
verify/    the gate suite (byte-stable, round-trip, eval, ledger)
```

**Discipline:** a new capability enters through an existing seam; a new seam
enters by decision (law 4). The kernel (ir + eval + ledger) is the moat; the
frontend is a projection and is never load-bearing. Revenue seams
(user-owned ledger, sync, deploy) are designed in from day one — chargeable
immediately, never retrofitted.

## Stack

| Concern | Choice |
|---|---|
| Kernel + server | Julia 1.11 (HTTP.jl) |
| Store | SQLite (direct, no ORM) |
| IR | `.valoric` JSON (canonical, RFC-8259-key-ordered) |
| Frontend | vanilla HTML/CSS/JS + `<canvas>`, no framework |
| Compute | Julia JIT — the fold runs natively, the canvas reads the projection |

One language computes (Julia). JS renders the frame loop (the canvas can't be
Julia — it runs in the browser). That is the only split, and it is honest: the
IR is the interlingua, the browser is a projection target, exactly as the
Haxe reference compiles to JS/eval/cpp.

## The canon (load-bearing laws)

1. **Closed algebra.** Discriminated unions, branded types, parse-don't-validate,
   illegal states unrepresentable. The IR is the only source of truth.
2. **Canonical serialization.** Key-sorted, no insignificant whitespace, integers
   only, byte-stable round-trip. Gate 1.
3. **No sentinels, no off-scale literals.** Option types, exhaustive matching.
4. **One name per concept** (D53). A bare-word grep returns exactly the concept
   and all its uses. New words enter by decision, never per feature.
5. **`state = fold(ledger)`.** Event sourcing at interaction granularity; the
   evaluator folds an append-only op ledger into an immutable `Rt`.
6. **Immutability.** Every step returns a new `Rt`; old snapshots keep answering.
7. **Glitch-free pulse.** Topological derived-cell re-eval, one pass per write.
8. **Interactions are data, not closures.** `press`/`edit` read an action off a
   node and turn it into a write; one pulse; never a crash, never a no-op.
9. **Ledger is the moat.** Append-only `events.jsonl` + `versions.jsonl` + `HEAD`,
   SHA-256 version DAG, torn-tail recovery, derived (never chosen) hashes.

## The face (iA × Dieter Rams × Scandinavian × Hooked)

Achromatic surfaces and type carry the interface. The artboard (the sim) is the
only colour on screen. Neutral voice: a surface string is a **noun**, a
**value**, or a **command** (≤2 words) — nothing else. No second person, no
roadmap state, no apology. Density is the signal of a tool. Space is conserved:
a box is sized by its slot, never its content. **Displayed = ready** — anything
rendered is wired and working the moment it is seen.

**Simple surface, composable depth.** A child or a grandma operates the screen
— a seed field, a play/pause, big touch targets, no jargon, no mode errors. The
same surface, through rule composition, builds PhD-level generative systems: the
IR is the interlingua, every control is a projection of it, and depth comes from
combining basic rules, not from expert-only panels. The proving surface is the
gentlest one; power is reached by stacking, not by unlocking.

Type: a single grotesque (Inter / Helvetica Neue / SF Pro), 11/12/14px, rows
24px, hairline 1px, **radii 0** (Scandinavian/ark — no rounded corners, ever).
The 60/30/10 split: 60 the sim, 30 the controls, 10 the state strip. The crayon
(one accent) marks state only.

**Motion is feedback, never decoration.** The sim frame is motion as content —
that is the artboard, the only place colour and continuous motion live. Everywhere
else, motion is a *microinteraction*: a purposeful, short (≤150ms), causal response
that shows what happened and directs attention to what changed. A spawned body
blooms; a value ticks up with a number-wobble; a toggled switch slides; a pressed
button depresses and releases. These microinteractions are the **attention
mechanism** — they make causality visible, reward the hand, and guide the eye to
state. Easing is ease-out (fast-in, settle). Nothing loops, nothing bounces for
its own sake, nothing autoplays. If it isn't answering "what just changed," it
doesn't move. Keyboard-first (arrow keys move, D/M toggle viewport); every
pointer action has a keyed equivalent, and focus is always visible.

**The Hooked loop is the product.** Trigger (a seed, a blank canvas, a shared
world) → action (press, drag, type a rule) → variable reward (a generative world
that is never the same twice) → investment (tune a param, save a seed, share a
link). The evaluator's immutable `Rt` makes every step replayable and every
investment recoverable — the ledger is the moat and the retention hook.

**The emitter is the center.** An emitter is a generative source: seed + rules →
a stream of bodies/worlds. The GUI is built *around* emitters — every screen is a
grid of emitter blocks. The attention mechanism (microinteractions) wraps the
emitter: a spawn blooms from the emitter block, a burst ripples outward, so the
eye always traces back to the source. Power users stack emitters; beginners get
one. The emitter is the noun the whole interface is organized around.

**Verified view — what you see is the ledger.** The canvas and every block render
the *verified* projection of the IR + ledger state, never a placeholder or a
half-wired draft. "Displayed = ready" is a honesty guarantee: the pixels are a
proof, not a promise. The hash DAG means the view can be audited; a block shows
its verification state (clean / torn) as a single hairline mark. No loading
spinners, no "syncing" — the fold is local and instant, or it isn't shown.

**Ownable blocks, billboard logic — it costs money.** Every DOM block is a space
that can be owned, like a billboard: you claim an emitter block, you own its
output and its stream. Owning a block costs money (the chargeable seam) — rent a
billboard, buy an emitter slot, lease a corner of the grid. The ledger records
ownership; the block renders the owner's mark. Empty blocks are the marketplace;
a full grid is a valuable surface. This is the revenue model made spatial: screen
real estate is finite, ownable, and priced — advertising logic applied to the
app's own canvas, never a third-party ad network.

**Command grammar: Cmd/Ctrl+0–6.** Seven top-level commands, one keystroke each,
no nesting, no menus: `0` focus search, `1` new emitter, `2` play/pause, `3` step,
`4` save version, `5` share link, `6` deploy/own block. The number row is the
whole command surface; everything else is a microinteraction or a search result.
Pointer equivalents exist (the 60/30 control strip), but the number row is the
fast path and the A11y anchor.

**Fuzzy search is the front door.** The entry surface is a single fuzzy search
box (Cmd+0). Type a seed, an emitter name, a block owner, a command — fuzzy
match ranks results by relevance, forgiving typos and gaps. A child types what
they remember; a power user types `emt grv` and lands on the gravity emitter.
Search is the universal navigator: no tree to traverse, no mode to be in. The
index is the IR + ledger (everything is searchable because everything is data).

## Build laws

- **Surgical minimalism.** Every line/token justified or absent. No scaffolding,
  no placeholders. The fewest correct lines that fully solve the exact ask.
- **Chargeable from day one.** Revenue seams (user-owned ledger, sync, deploy)
  designed in, never retrofitted.
- **The real thing as it is.** What is on disk *is* the product. No prototype
  branch, no "we'll do it properly later."
- **Gates prove, specs think.** Gate against the mature thing, not the half-wired
  shape. A gate that needs prose to pass is itself the defect.
- **Cost-per-km (D43).** Spend is fuel, progress is distance. The cheaper route
  that arrives beats the faster burn that might.

## Naming

- IDs: single word, no type suffix (`cnt` not `count-label`).
- Kinds: 2–4 char abbreviation (`txt`, `btn`, `lst`).
- Actions: short imperative (`set`, `keep`, `push`).
- Layout: `col`/`row`/`gap`, never `column`/`spacing`.
- Case encodes category: `PascalCase` types, `UPPER` constants, `lowercase` ids.

## Session discipline

- 150k context hard ceiling. Land a verified unit before the wall.
- Read `DOCS/VALORIC.mdx` (the one live source of truth) before proposing.
- Disk is the only memory. A handoff names the next task, its file, and the
  question it inherits.
