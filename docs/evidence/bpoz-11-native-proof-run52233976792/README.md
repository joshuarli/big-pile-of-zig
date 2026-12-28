# BPOZ-11 repaired native proof (failed)

Source: `1eff127617f1861dfbb416c9098407befc218a6e`. Workflow: `5b72939569da5f6c9a45197690303b7781f3b1bc`. Run: 52233976792. This evidence-only branch preserves exact original GitHub artifact ZIP bytes, and is not a production change or qualification approval.

## AMD64

- Artifact 18024884470, byte size 4054143, SHA-256 `06efc4dbc9f267bac658c44486f8d5561d8670f9082f557afd937467bad3a565`. All 23 file checksums in the original artifact manifest were verified.
- Native provider/ACVP/CAVP results: 65 passed, 11 skipped, 0 failures; native vector step passed. Exact native differential rows: 3611, SHA-256 `4c590475eb9f4feb29434f8d8d7d74140bfc1b4b539314b4626fd857c558db4c`, identical to the first run.
- Pinned clang 23.1.5 / mold 3.0.0 static C smoke linked, passed the fleet verifier and executed. Rust/Cargo pin and locked crate acquisition passed. Offline Rust oracle compiled, then fleet static verification refused its GCC-built object provenance (`.comment GCC: (GNU) 9.4.0`). No independent oracle output or comparison was reached.
- OpenSSL 3.6.5 exact peer source/inputs acquired, its static C smoke passed, and source compile failed at missing Linux UAPI header `linux/mman.h`. No TLS peer interoperability was executed.
- Timing retained as HELD for a genuinely quiet native deployment host. This does not demonstrate side-channel resistance or owner production sign-off.

ARM64 still running when this receipt was created; its independent archive will be appended. Do not claim cross-architecture equality for this run until then.
