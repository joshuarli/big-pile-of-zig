# BPOZ-11 repaired native proof (failed)

Source: `1eff127617f1861dfbb416c9098407befc218a6e`. Workflow: `5b72939569da5f6c9a45197690303b7781f3b1bc`. Run: 52233976792. This evidence-only branch preserves exact original GitHub artifact ZIP bytes, and is not a production change or qualification approval.

| Native architecture | Artifact | Bytes | ZIP SHA-256 | Files verified |
| --- | --- | ---: | --- | ---: |
| AMD64 | 18024884470 | 4054143 | `06efc4dbc9f267bac658c44486f8d5561d8670f9082f557afd937467bad3a565` | 23 |
| ARM64 | 18026705042 | 4022052 | `3f6843c783737c06a501fe7ccf6e6c279295fb17346ddb2dcf2b88750171749e` | 23 |

The exact ZIP digest and every original manifest member were independently verified, with no missing/extra/duplicate entries. Both architectures:

- Native provider/ACVP/CAVP results: AMD64 65 passed/11 skipped/0 failures, ARM64 72 passed/4 skipped/0 failures; native vector step passed (4742 passed, 294 explicit skips). Exact 3611 native differential rows SHA-256 `4c590475eb9f4feb29434f8d8d7d74140bfc1b4b539314b4626fd857c558db4c` and 5036 vector verdicts SHA-256 `1a13adda9c2995f53d75cf01f2d7b1a4ec871f73c47fad675d5ecbe926afc52d` are byte-identical across architectures, and match first-run receipts. This demonstrates native cross-architecture agreement, not independent Graviola agreement.
- Pinned clang 23.1.5 / mold 3.0.0 static C smoke linked, passed the fleet verifier and executed. Exact Rust/Cargo pin and locked crate acquisition passed. Offline Rust oracle compiled (AMD64 10.14s, ARM64 7.39s), then fleet static verification refused its GCC-built object provenance (`.comment GCC: (GNU) 9.4.0`). No independent oracle output or comparison was reached.
- OpenSSL 3.6.5 exact peer source/inputs acquired, its static C smoke passed, and source compile failed at missing Linux UAPI header `linux/mman.h`. No TLS peer interoperability was executed.
- Timing retained as HELD for a genuinely quiet native deployment host. This does not demonstrate side-channel resistance or owner production sign-off.

The next inert wrapper-only repair is `1fb143c57221eca6f3a7f27c16cc7bb1812b310c`, explicitly selecting the already-proven native LLVM musl CRT and using the already verified bundled Zig UAPI headers as read-only test-peer inputs. No provider/source change, verifier bypass or disabled OpenSSL feature.
