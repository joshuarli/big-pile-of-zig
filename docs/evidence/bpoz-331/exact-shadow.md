# BPOZ-331 exact post-reference helper shadow

[Run 52535537048](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52535537048)
built on native Linux AMD64 and ARM64 from `4a57c688bf8ed49a68a651fabcb4f5ffc5260000`; its
application, library, compiler and registry inputs match promoted main
`f95f0d4047e7d72aabe1813d836346b7701e498c`. The six candidate XSH helper blobs, existing Python
donors and existing caller envelope were bound exactly. No production caller,
source pin, image cache or protection set changed.

On each host the native and Rust validators passed all 93 single-record,
49 legacy shadow, 57 structured-primary and 23 actual caller controls.
Each archive contains all 666 traced invocations. The independently verified
published b293 bootstrap matched the original caller for 19 individual
records and both architecture aggregates. Buildlib cold acquisition and warm
reuse passed; both XSH products saved and reloaded the actual image with its
original config and rootfs identities, and passed all four installed capability
observations. The legacy capability value remains `musl` / `1`; installed
package `musl-1.2.6-r2` is separate provenance.

| Architecture | Native product SHA-256 | Verified raw archive |
| --- | --- | --- |
| AMD64 | `2000b7fe41772bc13db5e47357947a68697cc5bc98fa6fe01d0e1b522d3cc7e9` | [18150913076](exact-shadow-amd64.zip) |
| ARM64 | `9a1c6ab7cca7757a3c1d89b62bd298fe46cfb79671f591d77f58a71134cfbecc` | [18149679902](exact-shadow-arm64.zip) |

Both workflow jobs failed *before Docker* at the original clean-check guard.
Neither archive contains the built executable; the raw proof is complete for
the steps that ran, not for isolation. SHA-256, all member CRCs, product
identities and outcome counts were independently inspected in both archives.
[Exact structured receipt](exact-shadow-receipts.json) records the members.

[Run 52537940456](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52537940456)
independently repeated the unchanged legacy host caller at the same proof
commit/tree. It created only
`tests/gates/linux/__pycache__/check_record.cpython-314.pyc`. The
original guard refused the dirty checkout (exit 1 before Docker). A separate
clean checkout of the same tree reached a deliberate proof stub (exit 74);
this was a preflight check, not a container or isolation pass.
[Unmodified diagnostic receipt](exact-shadow-clean-preflight.zip).

[Run 52538290673](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52538290673)
rebuilds only the missing native binaries on the same inputs, uploads the
executable bytes and prior/rebuilt SHA comparison before running only the
optional original isolation shadow from a separate clean exact checkout. It
does not repeat the validator matrix. Caller activation is held.

AMD64 [job 162549153841](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52538290673/job/162549153841)
passed the original outer, fresh and relocated isolation profile, all six
runtime shadow success logs, all four refusal controls and the exact
one-profile native structured receipt. The product archive 18151602699 and
[raw receipt 18152112021](exact-isolation-amd64.zip) passed independent
SHA-256 and ZIP member verification. Both executable members are true native
static x86-64 ELF. The bootstrap is identical to the initial qualified
published Rust b293 product. The rebuilt ZXSH is **not** byte-identical:
previous validator digest `2000b7fe41772bc13db5e47357947a68697cc5bc98fa6fe01d0e1b522d3cc7e9`,
isolated rebuilt digest `1e599544cff15f36a547610faaa0b39bf97e0df15f0baefb72aa519b809ccabb`.
Do not associate the earlier validator corpus proof with the latter ELF.
No caller activated.

ARM64 [job 162549153137](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52538290673/job/162549153137)
was cancelled at its 28-minute limit. Setup took one second, then
`git fetch --depth=1` of the exact source did not return or report an
underlying error before cancellation. No compiler, image, isolation or
executable-upload step ran. [Exact masked log](exact-isolation-arm64-checkout.txt).
The same ref was fetched in eight and seven seconds on the immediately
preceding clean-check diagnostic worker; [BPOZ #174](https://github.com/joshuarli/big-pile-of-zig/issues/174)
documents an earlier hosted checkout stall. This job was an official GitHub
`ubuntu-26.04-arm` Azure worker, not a Niceforge guest. This is runner
admission evidence, not an ARM64 runtime failure or a new Niceforge ticket.

Do not rerun the full matrix. A future ARM64 runner admission must show
native host, successful bounded exact checkout, the locked image and the
existing Docker/sandbox envelope. Once the first checkout succeeds, a local
non-shared full clone can provide the second clean checkout without another
remote fetch. Niceforge's current sealed checkout has no Git directory or
Docker and is not an equivalent proof for this gate.

[AMD64-only actual caller replay](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52543709001)
reuses the retained isolated binary, no compiler or synthetic cases. The
[untriggered ARM64 template](https://github.com/joshuarli/big-pile-of-zig/commit/0dd485f892533228ad3596446b40838e58a070f6)
must bind a verified ARM64 isolation artifact before activation. Do not
duplicate the AMD64 replay. Overall caller activation is still held.

AMD64 [artifact-only job 162567815735](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52543709001/job/162567815735)
passed all 23 actual envelopes on the **same retained isolation binaries**:
19 single records, two historical shadow aggregates and two current
structured-primary aggregates. All three arms returned zero with identical
stdout and empty stderr for each row. Independently verified ZIP SHA-256,
148 member CRCs and all 138 raw stdout/stderr members in
[artifact 18153632395](exact-rebuilt-caller-amd64.zip). No compiler or synthetic
fixture matrix ran. This closes the AMD64 actual caller/identity join; the
original synthetic fixtures remain proved on their separately bound earlier
build. ARM64 remains blocked on native isolation runner admission. No
production callers or policy changed.

ARM64 [admission-and-isolation job 162588020382](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52549557299/job/162588020382)
passed the bounded initial checkout, a separate full non-shared clean clone
of the exact same tree, the pinned bootstrap, immutable native image and
original outer/fresh/relocated profile. Product archive 18155629958 and
[raw receipt 18156897643](exact-isolation-arm64.zip) were independently
verified for complete SHA-256, CRC, native static AArch64 ELF and all six
positive logs, the four original refusal controls, one native structured
result and an empty isolation checkout status. The rebuilt native binary is
**byte-identical** to the earlier ARM64 full validator witness:
`9a1c6ab7cca7757a3c1d89b62bd298fe46cfb79671f591d77f58a71134cfbecc`.
The locked published Rust binary is also identical. Thus all earlier
93/49/57 fixture and 23 actual caller controls (666 traced invocations) are
already bound to the very same isolated ARM64 product. No duplicate caller
replay or native rebuild is needed. The prior hosted checkout timeout is
retained as actual historical infrastructure evidence, not a runtime
failure. Native isolation and actual caller evidence now pass on both
architectures; production caller activation is a distinct integration step.
