# BPOZ-342 diagnostic-only successor proposal (not a release candidate)

Base: exact prior diagnostic source ed2aa8385560bf1479983ed2f2eca77149e129a1, tree 998b27e0ee32d9150c50765446dafc9faddd84e2. Four authenticated downloaded source preimages:

- libs/process/src/status.zig 39ed34ac343e0445ac8e240a501a16fcd2492552
- libs/process/src/root.zig 8430ecba4286842b06ea085f130ea8daf3040529
- apps/zxsh/src/eval.zig 92144f14fd95e2f8e0e623128cdadbeef8dc0770
- apps/zxsh/src/ending_timing_diagnostic.zig f3493b65337fc761f84497927d4e6b6bfbee4aeb

Canonical evidence at 075cb5e73a8fcba402fc7f45c64d085b3272fe6e, docs/evidence/bpoz-339-acf28782-{release-hold,ending-timing,causal-recorder-hold}.json. Exact frozen script SHA-256 ac0e8f4b009e1cbab8c1738479cace69a7ba1b924bb59ecbb8ffefc398f35b37 stays unchanged (300 ms within, sleep 200 ms, child kill -TERM parent, child sleep 0.3 seconds). All archival wrong success rows remain status0 and stdout s2/ge/g; timings 357.337, 360.946, 357.761, 360.952 ms. Existing diagnostic traced only correct armed rows. The quiet 320 nonreproductions are not causal closure.

## Why this one observation matters

Existing recorder logs actual deadline, handler timestamp, relay checkpoints and forwards, wait term/empty (primary, relay.signal, scope_first), expireRun entry (primary, relay.signal, PID), expire end, timeout result, cleanup and final picked status. ~357 ms overlaps the ordinary handler around 207 ms plus existing 150 ms relay grace. Wall time cannot distinguish late signal scheduling from early relay that did not reap promptly.

- Child.waitChecking selects wake, runs checkpoint, calls Status.waitWoken, then returns null if outer deadline due instead of checking again.
- Status.tryWaitWoken tries to reap/cached-return a terminal term, but suppresses it when wake FD already readable. Status.waitWoken also returns null for either deadline expiration or ready wake FD; both PID and wake poll descriptors can be returned together.
- Eval scope-first enters expireRun for any null. If relay.signal nonzero it waits without scope deadline under existing signal grace; otherwise starts scope timeout cancellation. It then reports within expiry. Existing events identify branch but do not show why null occurred or whether terminal term was observed/suppressed.
- Exact b293 Rust eval/process blobs 656ac607961aec6b08ca12ac05eee2fc03505fe3 / 311126895a0b39bc4ecc0a333a99f8d4c1dbc87b: service_pending_signal checks within first; check_process_group forwards TERM if within due; cancellation retains first signal and grace through wait. Source-level equivalence alone does not establish matching terminal behavior.

## Diagnostic patch

Observe only already-read values. Pass optional local WaitObservation through waitCheckingObserved and waitWokenObserved; normal wrappers supply null. Diagnostic eval supplies observer only when armed. waitWoken records final result cause (none=0, term=1, wake=2, deadline=3), sticky fact that a non-stopped terminal term was returned by existing tryWait (may be cached, reaped or loss sentinel; not independent kernel-reap proof), sticky suppression fact, OR of suppression poll revents, and actual final PID/wake revents if a poll branch returned. Reset only final cause and final poll bits at each waitWoken slice. No extra poll, reap, signal, wait, time read, actual deadline, fixture modification or privilege, no record per poll. On final empty wait emit original wait_empty plus one wait_empty_detail sharing same existing timestamp. Handler's independently reserved event could interleave; do not infer chronology from adjacency.

Encoding: wait_empty_detail a = cause low 8 bits, terminal observed bit 8, terminal suppressed bit 9; upper bits zero. b = 16-bit suppression revents; c = 16-bit pidfd revents (low), 16-bit wake revents (high). Poll bit fields zero if not directly observed in final slice. Cause wake implies actual nonzero final wake revents; deadline implies no final poll revents. terminal_suppressed implies terminal_observed and positive suppression revents. No detail for successful terminal return, ordinary callers or disarmed diagnostic. Update existing driver/decoder to require header v2 and check one same-timestamp detail per empty wait, legal enum/flags and invariants above; preserve existing marker admission, all event ordinals, footer/seal/capacity/clock-domain/provenance checks. Old v1 decoder must not be used on new v2 output. No driver mutation or dispatch here.

Small control uses synthetic cached exit 7, private ready pipe, own PID solely for existing harmless pidfd_open; verifies wake null with terminal suppressed, deterministic immediately-due deadline null with terminal suppressed, then cached term remains. The control itself is not original 300 ms fixture and cannot reproduce original fault. It never signals/reaps a real process. Its zero-relative deadline is only local observation discriminator, never qualification input.

## Interpret future genuine wrong armed row

- Handler before deadline + no timely checkpoint, primary nonzero/relay zero at empty wait, cause wake and direct readiness: wait/checkpoint boundary ordering; determine whether checkpoint skipped at actual deadline. Early handler alone is not mismatch.
- Timely relay + actual child term observed/suppressed + final empty with scope-first: strong terminal/wake arbitration evidence, not proof of which runtime should win. Compare exact b293 equivalent actual ordering, verifying cancellation state/terminal disposition.
- Timely relay + no observed terminal + deadline/wake then grace: delayed reaping/control rather than proof of lost signal; assess whether existing deadline/cleanup matches b293.
- Handler at or after deadline, no prior observation, zero relay: possible valid timeout-first route, requiring actual matched b293 before any owner decision. Source-only countermodel or diagnostic control passing still HOLD.
- No wrong armed row, ambiguous/null detail, missing/suppressed trace or malformed/old decoder: HOLD. No full-suite rerun, deadline modification, release exception or source merge.

This proposal is source-local; no GitHub mutation, claim, release, native product qualification or new CI dispatch. Keep original gate and raw wrong outcomes.

## Local verification

- Exact four preimages and unchanged dependency blobs authenticated. git apply --check passes. Pinned Zig 0.17.1 formatter parsed the four proposal files with fmt --stdin; whole-file fmt --check also reports historical base formatting/deprecated aliases, not a requested formatting rewrite.
- First direct test invocation failed because standalone source copy lacked post_fork.zig; preserved status-unit-first-missing-dependency.log. Authenticated unchanged post_fork.zig and cpu_scope.zig from the identical old/current Git blobs before retry.
- Direct exact final proposed status.zig, pinned Zig 0.17.1, Linux x86_64-musl, Debug, libc linked, -j1, --test-filter 'diagnostic wait distinguishes': **1/1 passed**, three deterministic return observations and retained cached term. This compiles and tests the status observer only. The full diagnostic evaluator, integration of the observer across waitChecking and v2 decoder have not been compiled or run. No new original-fixture observations; HOLD remains.
