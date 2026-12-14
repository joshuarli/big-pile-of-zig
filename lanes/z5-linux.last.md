BPOZ-300 is implemented on `campaign/z5-linux` and remains open pending two lane checks. The worktree is clean. The final sweep and full native inventory are queued against the final ReleaseSafe build. Both native slots are idle, and the integrator’s shared pause flag has blocked the queue since 12:44 PST. The commits remain local.

| Commit | Change |
| --- | --- |
| `bfcbd64b` | Fixed conditional `Str` and `Bytes` arguments to `FsRoot.write`, with paired coverage for Rust’s rejection of an explicit `Union[Str, Bytes]`. |
| `7e3c4790` | Matched the macOS Linux module signatures, platform errors, fake observations, call logs, and SCSI, ATA, and NVMe fixture replay. |
| `be336ff3` | Propagated `test.unix_fake` into child scripts and matched terminal observations, ordered replay, and `unix.exec_env` interception. |
| `b2a6fd45` | Preserved record field types in constant lists, fixing the two `iw` native failures. |

### Verification

| Command | Exit | Decisive result |
| --- | ---: | --- |
| `build-slot.sh ./zig build zxsh-build -Doptimize=ReleaseSafe --prefix .work/tmp/bpoz300-qualified` | 0 | Built `zxsh` and `zxsht`. |
| `sh .work/tmp/bpoz300-proof.sh selection` | 0 | `39 of 39 case(s) matched; 0 differ, 0 invalid` with `--diagnostics exact`. |
| `sh .work/tmp/bpoz300-proof.sh focused` | 1 | `404 tests in 32 files: 39 passed as recorded, 154 skipped as recorded, 211 unsupported, 0 differ, 0 in rejected files, 0 missing, 0 extra, 0 spurious`. The ratchet reported `0 lost, 192 new`. The gains account for exit 1. |
| `build-slot.sh ../../zig build test --summary all` from `apps/zxsh` | 0 | `17/17 steps succeeded; 546/548 tests passed (2 skipped)`. |
| `build-slot.sh ./zig build check lint -j1` with a worktree-local `ZIG_GLOBAL_CACHE_DIR` | 0 | Check and lint completed. |
| `scripts/zxsh-ssh-fixture.sh exec scripts/zxsh-h2-fixture.sh exec native-slot.sh python3 -I scripts/zxsh-parity.py --sweep --candidate .work/tmp/base/bin/zxsh --reference "$ref"` | 0 | Base sweep of 1,569 files found `0 divergent, 0 invalid, 6 unmeasured`. |
| `sh .work/tmp/bpoz300-proof.sh sweep` and `sh .work/tmp/bpoz300-proof.sh native` | Pending | Both commands are queued through `native-slot.sh` with the SSH and HTTP/2 fixtures. |

Here `ref` is the pinned Rust binary at `/Users/josh/.xsh-z2-2c92eebef/target/aarch64-apple-darwin/verification/xsh`. The [proof script](/Users/josh/repos/big-pile-of-zig/.work/wt/z5-linux/.work/tmp/bpoz300-proof.sh) contains the exact parity arguments.

The 32 affected files have no remaining unsupported labels for `linux.*`, `test.linux_fake`, or `test.unix_fake`. Remaining labels include string `.base64_decode()` in `stdlib/linux.xsh`, `FsRoot.command` and guarded field access in `stdlib/linux_confined.xsh`, and unbound Unix PID 1 and process-group calls in `stdlib/unix.xsh`.

### Rust documentation defects reproduced

- On macOS, install `netlink_fixture` with `{"op":"genl_family","name":"nlctrl","id":16}` and call `linux.genl_family_id("nlctrl")`. Rust and zxsh both return `unsupported`.
- Install `network_replay` with `{"op":"network_dump","errno":1}` and run a child that only prints `ok`. Rust and zxsh both exit 0 with the replay entry unused. The spec says unused entries cause a nonzero exit. [Pinned XSH specification](/Users/josh/.xsh-z2-2c92eebef/docs/SPEC.md:7513)

ACCEPTANCE: not met