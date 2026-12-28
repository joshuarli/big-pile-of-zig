# ZXSH build reproducibility: observed generated-symbol instability

The full product-byte refusal in run 52231748720 is preserved beside this
note. First and second source build artifacts have identical zxsh and helper,
and differ only in zxsht .strtab compiler-generated anonymous symbol names.
No full-byte reproducibility claim. Native qualification is instead two fresh
independent executions of exact frozen artifact 18023654482 as authorized by
coordinator: source a0989daa534cfb2faf99ebbcbb8dd8b12c4f9d35, tree
5a03b1b766cc8b6379b568dc2dea16c69929cd17. This never strips or transforms
the product.

Pinned Zig producer laputa-systems/zig-build release
9572e4f3f4438a9abb2a97fb33c78e8488ad1e25 sources.lock.json identifies
Zig 0.17.1 revision be248cc1fdc3cc654f9ec8ba68514bcb93b204fe,
official source archive 23,183,076 bytes SHA-256
1e89bf06610b769a8c77676c6c8d54b093a0db60f4891f2f91014829012f0e24.
The exact source archive was independently downloaded and hashed in memory.
Upstream source:

* `src/codegen/llvm.zig:3882` formats generated `__anon_{d}` names using
  `@backingInt(uav_val)`. All 10,918 changed symbol-table strings match
  that numeric-label form, not file path or code changes. This is a
  concrete source-localized hypothesis for the observed defect.
* `lib/compiler/Maker.zig:580–585` parses build graph -j, sets the graph
  job count/async limit. `lib/compiler/Maker/Step/Compile.zig:176–185`
  spawns a compiler program; its argument-lowering source has no -j
  forwarding. Do not assume `zig build -j1` limits compiler work.
* `src/main.zig:1240–1247,3554–3558` parses direct compiler -j and
  uses it or `std.Thread.getCpuCount()` to set internal thread limit.
  `src/main.zig:6234–6247` sets async and concurrent limit in threaded
  compiler mode. `lib/std/Thread.zig:1134–1136` Linux getCpuCount reads
  sched_getaffinity and counts CPUs.

Followup hypothesis, **not tested**: two cold build-only diagnostic jobs in
same exact pinned toolchain, source, target, optimize mode and options,
each constrain only the build process to one available CPU via ordinary
process affinity and use outer `zig build -j1`. The pinned image installs
util-linux. Capture available affinity, exact command, build time, full
product hashes and same section/segment comparison; no host sysctl,
additional privileges, release-mode/strip changes or postprocessing. If
equal, this diagnoses parallel compiler nondeterminism; it is not a
recommendation to serialize all fleet builds. If still different, isolate
the compiler's generated anonymous-symbol naming independently. Upstream
producer fork patches must be checked against exact source scheduling
paths before making a compiler-fix proposal. Do not block exact-artifact
native qualification on this separate experiment.
