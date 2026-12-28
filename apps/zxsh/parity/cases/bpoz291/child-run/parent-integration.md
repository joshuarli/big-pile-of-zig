# BPOZ-291 persistent child integration candidate

This stage joins a real worker-owned child receipt to the selected test's
source-site bitmap. Both the child and parent are native, and no ordinary
non-coverage child inherits the reserved environment or extended worker
frame. The selected source constrains the direct child to a single literal
root filename, using the test context interpreter and a simple capture
assertion. The evaluator additionally binds runtime argv, executable, cwd
and private per-test trace directory. The worker reads exactly one bounded
receipt after the child returns, before temporary directory cleanup.

The collector verifies actual source digest, name and line/byte spans,
rejects duplicate/unknown observations and refuses a coverage report
rather than guessing when a selected child fails, disappears, supplies a
different revision or has incomplete evidence. The ordinary case verdict
is unchanged. Two selected paired controls run the same fixture with and
without coverage. The combined reference has one complete test, two
observed files, 4/4 source lines and 2/2 procedure entries (actual pinned
Rust report in this directory). Synthetic malformed-receipt tests are
validation controls only, not native execution evidence.

This is a source-only candidate pending the exact Zig app and paired
native qualification. Persistent root scripts are the sole new child
shape; generated test.expect/test.run_xsh scripts, branch/API traces,
imports in child scripts, dynamic modules, foreign processes, nested
child processes and partially observed or canceled children remain
unsupported for coverage. Do not promote Buildlib or other consumers
from this checkpoint alone.

## Focused extended-wire receipt

Pinned fleet launcher with verified Zig 0.17.1 x86-64 Linux musl payload
SHA-256 `aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051`;
`zig test coverage_child_wire.zig -O ReleaseSafe -target x86_64-linux-musl`
passed 2/2 with formatter check clean on exact extended wire blob
`bfa9685fa4978baa8555a1155e3d4fd19d14519a`. This verifies only the codec,
not the runtime producer, supervisor, or actual parent coverage report.
