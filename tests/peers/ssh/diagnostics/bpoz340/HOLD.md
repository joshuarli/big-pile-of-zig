# BPOZ-340 native witness: HOLD at tracee identity observation

Single approved [run 52554047905](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52554047905)
job 162603616016 executed diagnostic source
`1d5b0f931771ad3734b2e1d5321332c48f1218f8`
and candidate `344ae5366323be9289794e86c7a4d0e6cd92a680`.
The step failed with exit 2; upload succeeded. Independently downloaded
[artifact 18157693481](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52554047905/artifacts/18157693481)
is 3401 bytes, SHA-256
`ad4ce72a00de24408adef3fcab174f824ff28c9211cdecc36919b0544589ab86`.
It contains 16 files, including original and gate logs, exact source and
binary receipts. No generated keys were uploaded.

## Actual results

- Native Linux AMD64 runner UID 1001. Unmodified fixture consumer blob
  `e9cc23a9148d29d835ff5447698f3683fe0ddf7e`.
- Built stock image
  `sha256:412766eaca53c19262c529850cd096edcc41752409e6c745c11ae941fb32e619`.
  Actual AMD64 APK 2026.91-r0 SHA-256
  `cba11fe37aa85d7259ae44d494544e869bb58879e35124d0ba33b32c3b1201d7`.
  Installed `/usr/sbin/dropbear` bytes equal its exact 315008-byte
  archive member, SHA-256
  `c1febe8542a9e01285fc16f748c4a1dd00df0d420d442ec68be6554761cd5cf4`.
- Original native consumer SHA-256
  `bb2ac0659652989827ab6367ca1721e3e980fea20a36365837b7e8ee94ff3b95`.
  Natural unchanged original again returned 0 with verdict
  `ssh-peers: dropbear cancel: SKIP peer ignored one TERM and bounded close`.
  This is a skip, never acceptance. Daemon recorded actual public-key
  authentication and normal connection exit.
- Diagnostic tracer binary SHA-256
  `b5d047e39c8ec0ea89b35c62996e88e8058f6cc8db32d27e5dbea4b85da6fcfa`.
  Default-policy own-child TRACEME and fork tracing did begin. The stock
  server authenticated the disposable key and forked its session child.
  Before verifying the command marker, the tracer refused the identity
  observation:

```text
trace-start root=6 mode=gate
fork parent=6 child=7
fork parent=6 child=8
fork parent=6 child=9
fork parent=6 child=10
fork parent=6 child=11
fork parent=11 child=12
trace-hold: cannot bind tracee image errno=13
```

The command-specific `same_dropbear` call combines `stat` of the own
tracee's executable with `stat` of the pinned daemon, so the raw diagnostic
does not distinguish the two failed observations. EACCES is a real refusal,
not proof of the hypothesized signal delivery. The unchanged traced consumer
returned 1, `ssh-peers: ERROR PeerClosedDuringScenario`. There is no
command-child marker, gate-held event, bound successful kill, signal
delivery, handler return or exec evidence. The strict runner stopped before
the distinct post-RxData control, as required. The earlier independently
recorded ready control remains historical evidence only.

## Disposition

The pre-exec inherited-handler hypothesis remains unproved. No donor patch
has been proposed or applied, no caller semantics changed, no retry or
capability expansion attempted. The original BPOZ-340 objective remains
open; the exact diagnostic artifact and refusal are retained. No upstream
submission. This receipt does not change the activated ref.

### Dedicated-host resumption boundary

A future separately authorized witness needs a quiet native AMD64 Linux host
able to run the existing disposable pinned peer on loopback, with an approved
tracing environment that permits both own-descendant signal tracing and
binding the stopped tracee to the stock executable identity. The identity
observation, sender-bound delivery, pre-exec handler return, actual exec and
positive post-cancel liveness are substantive admission conditions; none may
be dropped simply to obtain a green trace. Keep the natural original and
separate ready arm unchanged and retain raw traces. A source-instrumented
donor could separately establish behavior of the instrumented binary, with
its own source/build/product identity and timing perturbation recorded; it
would not establish that stock 2026.91-r0 actually lost the signal. Do not
conflate those outcomes or advance a donor fix without an accepted causal
witness.
