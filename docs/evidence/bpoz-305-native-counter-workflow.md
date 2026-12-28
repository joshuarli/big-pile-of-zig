# BPOZ-305 native counter diagnostic workflow (staged)

This inert workflow selects baseline `a0989daa534cfb2faf99ebbcbb8dd8b12c4f9d35`
and the independent counter source `545a9df212478d94a977d1d0ad92de870cb9003e`,
current pinned qualification image input
`7ec953cf5a9b95266318bf4b1534c1fd266b77a6`.
One AMD64 job, no ordinary PR/default branch triggers. Activation ref is
`dot/bpoz305-counter-proof-activate` and requires coordinator scheduling.

Build the baseline, explicit feature-off, and feature-on native static
musl products with pinned Zig 0.17.1 and identical ReleaseSafe, target and
native-test flags. The direct standalone ZXSH package graph installs the
same three intended tools; this is a diagnostic, not a proof of the root
production graph. All three use a common a0989 version stamp strictly as
a controlled comparison input; actual source HEAD/tree and command
receipts are recorded separately and no binary is a release product.
The fixed in-container source path and disabled cache input network
avoid unrelated variation. Verify each ELF with the existing native
musl/static verifier; compare full binary digests and executable .text
section digests for baseline versus feature-off. Failure of the code
section control remains a hold, but the functional controls still execute
and retain evidence.

Six compact serial list/byte/control families at n=64/4096 compare
exact output and status for all three builds, with repeated enabled
observations. Additional pinned semantic witnesses exercise deadline,
self TERM and errdefer, trace stage pairing (normalizing only the two
documented clock fields), and one native coverage test. No active
execution-time measurement is taken. The controller requires exact
opcode totals, bounded allocation attempt/success counts, repeated
ordinary counts, nonzero deadline/signal/trace/coverage observations,
and absence of any observer file on the baseline/off products. The
current a0989 source has no identified fuel limit control, so the
receipt marks fuel not applicable, not passed. All results remain
diagnostic-only; no shipping performance or parity claim.

Workflow YAML/Bash and embedded Python parse checked, the bounded
ELF section parser exercised on the actual pinned Zig compiler ELF.
The controller and full product workflow have not run. The new
outer-entry lifecycle candidate must pass its focused leaf test before
activation. Do not merge this observer or workflow into shared production
source without independent justification.
