# BPOZ-331 alternative XSH isolation probe: staged native proof

Do not substitute this alternative for the original socketpair probe or
the original Zig consumer on the basis of source review, local marker
negatives, or this draft. The new named abstract AF_UNIX stream tests a
stronger differently shaped operation. Accepting that alternative is an
explicit later owner/coordinator decision, native ARM64 separately.

Use exact #217 merged source a07d7a84c503e6099de165be6060439abe3bd890
(tree892e56872b0168689aba568da0a631a32ed92347). Native x86 original
qualification workflow52236084756 isolation job161534670284 passed
original Python and Zig isolation profile. Same source workflow's M3
job161534670206 saved exact qualification image cache key
linux-qualification-image-amd64-45e0108b86cb868fb4246bb7d4254ca48715b3a4978bc972c2aec7b2c4a905cf
and image ID sha256:61dc9a578997fdf35d5ece06cc73a49e9757a842c9ac096a250cce2760ef30ba.
The isolation job's independently built image ID was different; no claim
that its prior result proves the actual restored M3 image. This witness
requires the exact cache and image ID, authenticates source blobs and
re-runs the complete unchanged isolation profile in that actual image.
Cache missing, wrong ID or unavailable native isolation is not success;
no image rebuild or substitute.

Exact candidate probe at e67a4fce1bae6b1270fdfa7c69e404e6d43cabf4,
tree6e75547f355754382e3c38521ae69841353afccd, blob455d16efd2167ac1db605a3eced391823e9c47e3,
source SHA-256 0a6fa2bd11156e1553cbf32e0fa1f07c190f79311ee6880276d4f611411a3297.
Exact frozen a0989 graph product archive18023654482 and exact source-native
Rust b293 verification archive17962940897; both ZIP hashes, matching
reference provenance and all six native product hashes authenticated.

The same existing approved qualification capability envelope as
verify-linux-container.sh, CAP_SYS_ADMIN and NET_ADMIN, seccomp and
AppArmor unconfined, in dedicated disposable hosted VM. Additionally
outer Docker --network none for safety containment; not evidence by
itself of inner isolation. No new capabilities, host namespaces, host
devices/privilege expansion, sysctl or production configuration changes.

1. Unchanged container-inner.sh executes its original Python probe and
   actual native original Zig isolation consumer, including sentinel
   and denied-source behavior. Strict exact source revision, compiler,
   native execution, profile pass, no skip/unavailable and logs. Do
   not claim candidate probe replaces them.
2. Dedicated private scratch marker and outer namespace identities.
   Only visible-marker and no-opt-in negative candidate probes outside
   nested namespace; test code refuses before any external connect.
3. Existing exact sandbox-exec shim starts inner invocation; independently
   require both net and mount namespace IDs change, only lo present,
   empty main network routes and external IPv4 route lookup refused,
   marker absent. If namespace not admitted, unavailable. No opt-in
   before these actual observations.
4. In that verified namespace run original Python socketpair positive,
   independent Python named abstract listener/connect/accept exact byte
   positive, then opt-in only there and run exact XSH candidate probe
   on both source-bound Rust and Zig. Require exact pass text, no stderr
   and status0 for each. Raw status/logs retained per control, actual
   marker/namespace restored outside. No external TCP attempted in
   any non-isolated arm. If independent named stream refuses, explicitly
   report unavailable alternative and retain original socketpair; if
   runtime fails after positive independent control, actual defect.
5. Require actual terminal marker and original profile receipts before
   workflow green is considered successful. No caller/source/production
   pin changes.

Source-only draft, syntax checked, no native execution yet. Trigger
branch proof/bpoz331-isolation-native only after capacity review.
