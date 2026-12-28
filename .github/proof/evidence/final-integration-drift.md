# Reference refresh: exact source drift decision, source-only

The active exact a0989daa534cfb2faf99ebbcbb8dd8b12c4f9d35 b293 candidate
native proof is valid only for that source and actual frozen product.
The original #198 source delta reconciled canonical side
4d4a7908ff2d62ea9997899af341245d2656a45a on main
9decd4a6cbade1e78235ef3d85b0fccfa15f2ba6. Existing historically
tool-generated b293 scoped passing.txt is unchanged, exact Git blob
12fca8a70d785302b1a3e73bf742afc3f8c3f9ae at cdae8f93/#198d819/4d4a/a0989.
Pin switch activates this existing 17,774-ID scope only after qualifying
exact integrated revision; no new gain promotion by hand. Old6aa scope
stays intact.

## #217 landed / #218 prospective

#217 actual main a07d7a84c503e6099de165be6060439abe3bd890 changes 26 paths
relative9decd: docs/TODO, CI/native gate scripts, qualification receipt
helpers, docs/cache tooling, and test image recipe. Root build.zig changes
qualification-receipt import/step and docgen block, no zxshDependency or
zxsh-build graph hunk. No actual runtime library changed. The
apps/zxsh/build.zig blob802756ea170d000abc2d8865d8b61e1e57733b4d is exact
same across9decd/a07d/#218 head34031a81/a0989. #217 is predominantly
infra/docs, but final exact-source version/tree must be authenticated.

#218 prospective head34031a8173eb6198ca6f80178a62bf48181e3dce, synthetic
merge5fe5850181bfc7519dc1ac8a8e2e5bf7e5995ac5. Parsed exact a0989 local
package manifests recursively (35 packages, no missing; includes test
and lazy dependencies), direct actual ZXSH runtime imports include libs
sys, stdx, process, regex, posix-regex, ssh; all changed in #218. Actual
content edits: sys legacy device bounds; PID1 subreaper prctl pointer and
owned child waitid reducer; regex scalarAt length-specific UTF-8 decoding;
SSH overlapping write-buffer @memmove and lifecycle/API cleanup; stdx,
process, POSIX regex actual source API migrations. These are runtime
source drift, not harmless prose. libs/extract and libs/tracy absent
from ZXSH package dependency closure; extract source and fault tests
still affect separate required archive gate. SQLite change test-only.

Recommendation approved by coordinator: let #218 complete ordinarily,
then one exact integration on actual landed #218. Freeze runtime-affecting
merges for the final exact product/gates; do not qualify a new revision
by inheriting a0989 product. Reuse authenticated same frozen source Rust
b293 artifacts; one actual new graph-built native-feature ReleaseSafe
artifact, two independent native and frontier runs of that exact product,
all consumer/paired/sweep/archive/endings/controls required. No follow-tip
reference target chase. Current independent pair must finish and remains
useful as exact comparator/observed gap partition, not final source.

## Dry overlap verification

Base9decd→canonical4d4a 105 changed paths; base→prospective synthetic
5fe5850 127 changed paths. Exactly three overlapping files. Applied both
base-relative unified patches independently and reconstructed the exact
ours/theirs fetched source blobs, recalculated all nine Git input blob
hashes, checked all base context and hunk ranges are disjoint; combined
content resulting hashes below. Actual landed main tree must agree with
synthetic before reusing dry result. No source ref was changed.

| File | Dry merged Git blob | SHA-256 |
| --- | --- | --- |
| build.zig | 41361b0d82922fa0b9eeb7cdb3daaf31100e5516 | 452b2ce33f73e6a9e944524defd8f9bdff9cfc976e1a34f922f33ce18f865b21 |
| docs/commands.md | 545d8b6af70a6a4f4c78a2a6fa523643cf738c84 | 6ad8e2435219d41f0ebcc1d6911eeed11970a09737ee1b51ab887195cfaa93a6 |
| libs/process/src/root.zig | 8430ecba4286842b06ea085f130ea8daf3040529 | dabb7a36a079335ad5f7bdbfbb902a14f58ddc0a5659f07652415434b737d5a5 |

Ours: build.zig parity/Buildlib lines156–180 vs theirs docs/receipt lines
1,398+,447; docs/commands.md ours native reference/Buildlib sections
428+ vs theirs distinct cache section124; process/root.zig ours
credentials/fd/limit/refusal fields near26–318 vs theirs std.mem/path
API migrations801+. No actual overlapping libs/extract source path.
No lost context or guessed conflict resolution.
