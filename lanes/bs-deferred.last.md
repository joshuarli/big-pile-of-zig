The Baskingspot resync is committed on `campaign/bs-deferred` at `6ca881f4`. The transport, lint, export, replay, and Z4 checks passed. Full native qualification remains open because of the Linux `io_uring` permission failure and four differences plus one rejected file in the wider zxsh inventory.

| Commit | Change |
|---|---|
| `b9e3200a` | Advanced TLS to `c26558c`, QUIC to `1657d6e`, HTTP to `1ad7aca`, and Ziglint to `d24901c`. Imported `crypto` at `94a4133` with its license and notices. Preserved the pinned compiler, local TLS 1.2 client, native production backend, and HTTP connection pool. Recaptured the OpenSSL replay. |
| `a8887932` | Qualified the provider integration and updated the native TLS client layout assertion for the new provider. |
| `b46b2dd6` | Fixed Ziglint’s self-lint findings. The root profile retains every enabled rule. Z037 and Z038 remain opt-in for the reasons recorded in provenance. |
| `c082f42c`, `6ca881f4` | Recorded the reviewed ranges, verification results, and remaining failures in both provenance files. |

[Provenance notes](/Users/josh/repos/big-pile-of-zig/.work/wt/bs-deferred/docs/provenance.md:208) · [Machine-readable record](/Users/josh/repos/big-pile-of-zig/.work/wt/bs-deferred/provenance.json:274)

### Build and test proof

| Command | Exit and result |
|---|---|
| `./zig build check lint --summary all -j1` | **0**. 37/37 steps succeeded. |
| `./zig build export --summary all -j1` | **0**. Exported 51 packages. |
| `./zig build export export-check gate --summary all -j1` | **1**. `export-check success`, with 651 files acquired. The direct M0 invocation refused a scratch directory inside its source checkout. |
| `./zig build gate --summary all -j1` from a disposable archive inside the lane | **0**. Fresh and relocated M0 consumers passed with independent empty caches and egress denied. |
| `./zig build test-unit -Dmodule=<module> --summary all -j2` for `crypto`, `http`, `grpc`, `quic`, `trust`, and `websocket` | **0** for each. QUIC passed 408/408. HTTP integration and end-to-end checks also passed, and gRPC TLS conformance passed 16/16 and built both peers. |
| From `libs/tls`, `../../zig build test --summary all -j1` with `-Dcrypto=native`, `-Dcrypto=auto`, and `-Dcrypto=auto -Dcrypto-approved-only=true` | **0** for all three. Native 1,123 passed and 16 skipped. OpenSSL 4.1.1 auto 1,202 passed and 9 skipped. Approved-only 1,127 passed and 84 skipped. |
| From `apps/zxsh`, `../../zig build test --summary all -j1` | **0**. 546 passed and 2 skipped. |
| From `tools/ziglint`, `../../zig build test --summary all -j1` | **0**. 498 tests passed and self-lint passed. |
| `./zig build test-unit -Dmodule=uring --summary all -j2` in the digest-pinned arm64 Alpine container | **1** on both attempts. 2 passed and 32 failed. The guest denied `io_uring_setup` even with seccomp unconfined and in the privileged rerun. |

TLS nonblocking, `tls-std`, and TLS 1.2 conformance checks passed. Linux kTLS passed 5 unit tests and skipped 11 live kernel cases.

From `libs/tls`, `../../zig build generate-replay-fixtures -Dcrypto=openssl -j2` captured the new flight with OpenSSL 3.5.10. `../../zig build bench -Dcrypto=openssl -j2 -- --filter=ClientHandshakeReplay --benchtime=1x` exited **0** and ran all three replay rows, `TLS_AES_128_GCM_SHA256`, `TLS_AES_256_GCM_SHA384`, and `TLS_CHACHA20_POLY1305_SHA256`.

### zxsh parity

The parity commands ran under `scripts/zxsh-ssh-fixture.sh exec scripts/zxsh-h2-fixture.sh exec` against XSH `2c92eebef`. Early runs staged temporary files under the primary checkout’s ignored `.work` directory. I interrupted that inventory attempt and repeated the checks with staging inside the lane.

- `--native-only` for all 14 Z4 closing files plus `tests/xsh/stdlib/net.xsh` exited **0**. **161 of 161 tests and 14 of 14 files match.** `--witnesses Z4` exited **0** with **55 of 55 IDs matched** after earlier intermittent SSH and H2 failures also seen on the base.
- `--diagnostics exact` for `local/bpoz246-https-trust`, `local/bpoz246-https-cert-file`, `local/bpoz246-https-empty-store`, and `local/bpoz259/h2-transfers` exited **0**. **4 of 4 matched, 0 differ, 0 invalid.**
- `--sweep` exited **0** on the base and resync builds. Each covered **1,569 files, 0 divergent, 0 invalid, 6 unmeasured**.
- The full ReleaseSafe `--native` run exited **1**. **15,877 tests in 1,072 files, 6,702 passed as recorded, 595 skipped as recorded, 8,569 unsupported, 4 differ, 7 in rejected files, 0 missing, 0 extra, 0 spurious.** The ratchet reported **7,307 baseline IDs, 10 lost, 0 new**, with every loss outside Z4.

The full-run differences were in `dd`, `tee`, `chmod`, and `stat`. The direct bounded `dd` invocation also timed out on the base. `tee` and `stat` passed focused reruns on both builds, and `chmod` passed with a shorter staging path. The GNU `od` file reached both the candidate and Rust reference watchdogs. No Rust runtime defect was established.

BPOZ-11, BPOZ-17, BPOZ-21, and BPOZ-24 remain open for production sign-off, the broader lint backlog, H3 mutation failure reporting, and QUIC loss-recovery qualification respectively. The worktree is clean, and the commits are local.

ACCEPTANCE: not met