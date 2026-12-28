# BPOZ-106 PID1 wait arbitration and convergence packet

## Pure scheduler

Pinned Rust XSH `b29303014`, `src/modules/unix.rs` blob
`507f9371b964290d5ec05798aefef50d3caccef8`, specifically
`wait_pid1_event_native` and `wait_pid1_wake`: drain children first,
then pending signal, then one bounded poll/recheck without deadline or
successive bounded polls with deadline; even a reached deadline probes the
wake descriptor with zero timeout before reporting timeout.

Existing ZXSH evaluator already implements that ordering. Move arbitration
into the shared `sys.linux.pid1.waitEvent` scheduler, parameterized by its
caller-owned observations, cancellation checks and clock. The live evaluator
adapter uses its existing child/status, pending signal and wake sources;
the scheduler executes no direct host operation. Existing millisecond
poll rounding (ceil, max100ms) and cancellation checkpoints are preserved,
not replaced by the Rust reference's nanosecond poll interface. Existing
PID1 setup, global child ownership, shutdown and signal policies are
unchanged. This is a source-bound mock model, not a live process-equivalence
claim.

- Exact previously integrated pure PID1 blob
  `2d874456bf164c6c1194322ac641ead83b23f5e5`.
- Exact tested expanded `libs/sys/src/linux/pid1.zig`
  `9cf4d976c52f20f2977f88fec1346b0b186b8124`.
- Frozen evaluator `a0989daa534cfb2faf99ebbcbb8dd8b12c4f9d35` blob
  `52217b7601a38eb3019f33b639be5fb0b649403d`; standalone adapter patch
  `79c7a05b535b782227331ca36e95a2abbe718d95` creates
  `c70ce4500cd98c97cae1fb77d94116832d8095b2`.

Actual native Zig 0.17.1 ReleaseSafe x86_64-linux-musl, pinned launcher
payload SHA-256
`aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051`:
**3/3** scheduler tests, 17 precise scripted observation traces and exact
wait durations: children vs simultaneously pending signal, first child
errno, known and unknown signal label, deadline zero wake ready/closed/
errno/idle, no-deadline one interval then second child/signal/no-event
observation, multiple timeout steps and fractional-ms rounding, immediate
ready, cancellation before drain/during wake/at recheck. **2/2** existing
pure OwnedChild tests retained every 256 exit code, every 64 signal,
stop/continue/core distinction, malformed/foreign/duplicate controls.

Focused command filters excluded the tests that call prctl: no actual
process signal, global child wait, child creation, prctl, live supervisor,
process-group mutation or privileged operation was performed. Actual
pinned ziglint, fmt and frozen patched evaluator AST pass.

```sh
./zig test -OReleaseSafe -target x86_64-linux-musl \
  --test-filter 'pid1 wait scheduler' libs/sys/src/linux/pid1.zig
./zig test -OReleaseSafe -target x86_64-linux-musl \
  --test-filter 'owned child' libs/sys/src/linux/pid1.zig
```

Receipt SHA-256:
```
98b296e8277c900901afed7be151ca5f24c53715da96c212675977984e3a941b  mock-test.log
e6714ce829ec7a6fdc7084296ae04ea85ef44940c4f455b7f9fe56799e145b55  owned-child-test.log
```

## Integration holds

The actual PID1 API deliberately drains all descendants, while the pure
`OwnedChild` reducer requires explicit exclusive child ownership. Do not
wire it into the evaluator's global reapAny without reconciling child
status ownership and retention. Existing global child failure currently
maps Unexpected to EINVAL, whereas the original Rust preserves actual errno.
Signal setup currently sorts/deduplicates and unblocks selected signals;
Rust loops supplied order (and appends SIGCHLD if absent). Existing shutdown
group checks narrow remaining groups over TERM/KILL and prohibit PGID1;
Rust final observation starts from original groups. Those are independent
real integration and safety gates and are not modified to manufacture mock
parity. No activation of global or privileged operations in this environment.

## Combined integration patch

`docs/evidence/bpoz-106/convergence.patch` blob
`400050428d52b68088b6f182d30ac322166c1b48` reconciles exactly the three
independently staged evaluator patches and explicit app/sys test registry
entries. An independent patch-parser replay verified every original hunk's
removed/context text against the exact common base, reproduced each
standalone resulting Git blob, merged all 17 non-overlapping edits and
ordered the three shared import insertions. The exact combined evaluator
and both test registries passed pinned Zig AST checks. No whole application
or native CI claim.

| Scope | Source branch / commit | Exact code / patch blob |
| --- | --- | --- |
| Partition host adapter and refined pure writer | `wip/bpoz-106-partition-adapter` `7fd459dff55add5ce5c0a1ab19c54681a2fbe8f4` | partition `13c713854c96b4b52074a777d5d16aeb3f931e9a`, host `13fbb182d8e5ed135409e5c0f172eab9befe5ed3`, app oracle `429d15d4533d5d8d932e3b55514df793c157e1f0` |
| Read-only block signature/info host adapter | `wip/bpoz-106-block-observe` `4c96f46cbdbd35f4524831f4a3e77342784da318` | host `7e03e8e341428fc1cad0627f5cd26dd40213db4e`, standalone patch `366133dbfba727daf9e535ff60f39865565d9933` |
| Lazy block discovery | `wip/bpoz-106-block-devices` `f7e77871cc6e975deebb0b548b711fc31244cc0e` | pure `de496781f0b59542170e42aa464d317c17828ac9`, host `efa51f15b97daeb1c0fc59d569f1ad88a17d00f3`, standalone patch `57e927f12703b4ed668556da6e5e74265553495d` |
| PID1 wait | this branch | pure `9cf4d976c52f20f2977f88fec1346b0b186b8124`, standalone patch `79c7a05b535b782227331ca36e95a2abbe718d95` |

Source registry patch baseline `apps/zxsh/src/tests.zig`
`dea969549635f5d17d44a8e94dd05a4a0aa651c4` -> combined
`d98ae63076ccd8e7ab5e0110932333ce5a5c644c` (host_partitions,
host_block_observe, host_block_devices).
Pure storage registry baseline `libs/sys/src/linux/storage_tests.zig`
`ef2701b87754374a8c03946b8905457598b4b44a` -> combined
`56103cea08248d371a09d0e12c3942b394b24ddd` (+block_discovery counter,
existing pid1 already registered).
Frozen combined evaluator output:
`912bb02e74db4349dce6ab745e2e2d4ea27baf65`.

The convergence owner should apply **only patch hunks** (not replace their
current merged evaluator or registry), preserving all semantic/tooling
changes, then verify effective code hashes and targeted native product
tests. Do not apply both the standalone patches and combined patch.
Keep the existing fake operations intact. All hardware, actual process
lifecycle, Linux/ARM64, full app native product and promotion gates remain
explicitly unqualified by these focused x86_64 proofs.

## Post-#218 resolved sys intake

The exact post218 graph candidate `8dbf435a7395f410bd80535aa3b8144b60ff22da`
was checked path by path. Partition baseline
`4206e7eeaab0354e9f3d451611d730236f8d2454`, PID1
`2d874456bf164c6c1194322ac641ead83b23f5e5`, and storage registry
`ef2701b87754374a8c03946b8905457598b4b44a` match the exact independently
tested source ancestry. Block discovery baseline
`cb3093f3a5d28c402b29c19a41d89e7defef7a55` differs from its older tested
donor `b20907b8c766cda85a5fad61714641a99ffde7fe` only by approved replacement
of std.fmt.allocPrint with allocator.print and std.fs.path.join with
std.Io.Dir.path.join. Both are present in the exact tested final lazy source.

The resolved code-only branch `wip/bpoz-106-sys-post218`,
`bfa02b2fc13f26bc9082b97c6e1a3733f0644ce1` is based exactly on 8dbf435a
and compare reports ahead4/behind0, only four modified paths:

| Exact commit | Path | New tested blob |
| --- | --- | --- |
| `fb28e0bc90ab95d8c0b9bcbb04a0fc22e09aad92` | partition.zig | `13c713854c96b4b52074a777d5d16aeb3f931e9a` |
| `ba018ec7cb021dfac6373609f06a784d1a867065` | block_discovery.zig | `de496781f0b59542170e42aa464d317c17828ac9` |
| `214d38a434e6707c1ff3e21518f17575d1ad5fd5` | pid1.zig | `9cf4d976c52f20f2977f88fec1346b0b186b8124` |
| `bfa02b2fc13f26bc9082b97c6e1a3733f0644ce1` | storage_tests.zig | `56103cea08248d371a09d0e12c3942b394b24ddd` |

All source output blobs were independently matched against the actual
tested local artifacts. The previously qualified strict scanner, signature
fixture, legacy device bound fix, swap layout, Linux exports and cross-
contract registry were independently checked unchanged on current graph
baseline. No old whole-subtree replacement and no new native runtime claim.
Convergence can cherry-pick these commits and apply only the evaluator/app
test parts of combined patch (skip final sys storage hunk to avoid duplicate
registration). The tooling lane owns future graph iteration.
