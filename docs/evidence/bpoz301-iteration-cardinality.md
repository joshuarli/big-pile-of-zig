# Checked iteration reachability follow-up

Base a6b4388daae7dfbbd68d01954a335761041780db
(tree 3a21224e7c8a27647ef7d3e92b3ac0a94bc7dd51), already independently
qualified on its 104 focused cases and original loop native witness.
Independent source-only continuation; not a correction to or blocker
for that qualified tranche. No candidate build or promotion.

The exact earlier receipt a833dde1266c0ff41aadb8cd4a050ddf8b82a4f1
records two existing false accepts: known-empty-binding and
zero-range-return, Rust check status2 (check.loop-no-break), a6b status0.
The separate outside-loop-nonempty-for-return case is Rust status0,
a6b missing-return status2. The source hashes of all three reconstructed
exact inputs match the original raw archive. Independently re-executed
check-only on the actual authenticated a6b zxsht and pinned Rust xsht;
never execute these potentially nonterminating programs.

The adjacent raw reference receipt adds 53 checked pairs and five strictly
finite Rust runtime cases. There are 19 targeted status mismatches, five
unrelated held differences (including the compact indexed-build refusal
for a nonempty named source and invalid signed minimum literal cases),
and 29 matching-status controls. Runtime controls establish the exact
first value for bytes, unicode text, positive-to-zero descending,
negative one-bound and negative descending literal range.

## Source change

1. Keep the existing LoopReach transfer algebra and separate structural
   Flow/unchecked divergence. For checked no-break analysis, store narrowly
   scoped per-for facts identified by the original AST statement. Compute
   them before declaring the iteration variable, while names resolve in
   the iterable's actual lexical scope. Overwrite/remove stale proof on a
   subsequent check. Retain only facts that add useful information.

2. At immutable local declaration, retain proven empty text, bytes or list
   cardinality (including empty spreads and stable immutable aliases).
   Never re-resolve a stored initializer by name after shadowing; never
   derive facts from mutable bindings, global/constant captures,
   computed branches or unknown values. No nonempty *binding* fact is
   used to prove a first item. The raw Rust checks specifically accept
   mutable-empty and mutable aliases, global/constant empty capture and
   computed empty bindings; these remain conservative.

3. Only a checked builtin range with literal representable bounds can
   contribute a new range fact. Equal endpoints are empty without
   evaluating an unknown call; recognize descending/equal negative and
   maximal positive signed endpoints by comparison only, no arithmetic
   overflow. Range spelled as a shadowed procedure, computed or bound
   numbers, unknown or side-effecting bounds stay opaque. Rust accepts
   no-break loops involving unequal or unknown ranges even if the body
   has no exit; preserve that old conservative transfer. On a checked
   unequal literal range, either the runtime bounds check fails or at
   least one item exists, so the existing uninterrupted first-item return
   proof may remove the first condition. The same applies only to
   nonempty literal Str/Bytes. The original loop body divergence and
   reachable break/continue guard remain. No unsafe first-item elimination
   from a name, arbitrary expression, zero range or malformed bound.

4. New unit source checks 48 target/unchanged controls in preparation
   mode only, five finite first-item execution outputs (no infinite or
   huge range execution), and two allocation-failure preparation cases.
   Five unrelated raw differences explicitly remain held. Before any
   promotion independently qualify these source tests, all 104 unchanged
   a6b direct controls and exact prior native loop/Result witnesses.
   The 53 raw direct pairs describe the current baseline and Rust oracle,
   not the unbuilt candidate. No timings, shipping or macOS/ARM claim.
