# BPOZ-337 second real fixture proof; cancellation remains distinct

[Run 52242915728](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52242915728),
job 161556291806, exact source
`5e7192ae1b5203f2fb20580f9f5501bed1e57e98`, exact one-job proof
`2e07d25c792e083b168f254974ade43aad05a5b3`. Verified independently
downloaded [archive 18028228479](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52242915728/artifacts/18028228479)
8356 bytes, SHA-256
`fd0d54dab9cea2ec35bf19693dc2298781dfbf4a9954506126c8599b2a17e3ac`.

## Actual fixture repair

Same actual regular Dropbear image
`sha256:969bf4e50abd3b7c07d23e8b0ef9c4efb45c79b419a9110d6d4b54b25a03ec6b`
generated the old root-owned mode-0600 public key, unreadable to the
ordinary runner, and the repaired UID1001/mode0600 pair, readable.
Exact host key checked against known_hosts; authorized key accepted,
wrong generated key refused, and server advertises publickey with no
password method. Original peer suite: pass8, skip1 (Dropbear cancel),
fail0. OpenSSH all four, Dropbear handshake/host-key-reject/exec, and
malformed KEXINIT all pass. No previously failing key read remains.

All **four** existing rekey cases pass, including the special
Dropbear peer-initiated rekey. Actual special container IMAGE
`sha256:0657c572b25151936807955e934d95b211b48e8b0af0ee0d3f6d69fbbd8880aa`
matches the built pinned short-threshold image ID, /root/.ssh owner0
mode0700 and authorized_keys owner0 mode0600 verified. Daemon reports
actual public-key authentication success. The previous special
EarlyEndSession/AuthRsp failure is gone; no account mutation,
permission expansion, threshold or host-key change.

## Original Dropbear cancellation: deliberately not qualified

Original consumer and all nine cases ran unchanged (only pre-cleanup
daemon/process observations added). The original cancel row is still
an explicit skip; hence the stricter one-off workflow correctly fails
its final 9/9 assertion despite green key admission and 4/4 rekey.

The distinct diagnostic consumer waits for first actual RxData before
the same existing one TERM, bounded close, unchanged deadlines and
infinite-output command. It logged:

```text
ssh-peers: readiness control observed RxData before original TERM
ssh-peers: dropbear-ready cancel: PASS
```

Exit 0. This proves actual pinned Dropbear can respond to this signal
once the command has started. It is not a substitute for the original
immediate-on-exec-ack cancellation case. The ready diagnostic snapshot
briefly shows a sleep child reparented to PID1; no whole-process-group
cleanup claim is made.

### Strong source-level race hypothesis

Pinned 2026.91
[svr-main.c](https://github.com/mkj/dropbear/blob/DROPBEAR_2026.91/src/svr-main.c#L432-L452)
installs a TERM/INT handler that only sets the server session exit flag.
[dbutil.c](https://github.com/mkj/dropbear/blob/DROPBEAR_2026.91/src/dbutil.c#L301-L365)
forks the remote command; the child explicitly resets SIGCHLD but
not TERM/INT, while the parent returns success and exposes its PID
before shell exec. [run_command](https://github.com/mkj/dropbear/blob/DROPBEAR_2026.91/src/dbutil.c#L398-L412)
later resets SIGPIPE and execv loads the shell. The actual signal
handler [sessionsignal](https://github.com/mkj/dropbear/blob/DROPBEAR_2026.91/src/svr-chansession.c#L427-L474)
sends TERM to the child's PID. Thus a pre-exec TERM can be consumed by
the child's inherited server handler without reaching the eventual
shell; caught dispositions reset on successful exec, consistent with
the successful post-RxData witness. The common channel close path
[waits for child exit](https://github.com/mkj/dropbear/blob/DROPBEAR_2026.91/src/common-channel.c#L275-L316),
explaining the original failure to close if the TERM was lost.
We did not trace the exact kernel signal delivery in that run, so
timing is a strong source-and-behavior attribution, not proven
instruction tracing.

A distinct donor/compatibility follow-up should preserve the immediate
cancel test and explore correct signal handling across fork/exec,
with independently accepted before/after server evidence. Do not
silently alter the pinned package or weaken BPOZ cancellation semantics,
or convert an observed unsupported outcome into a pass. The fixture
key ownership and secure rekey admission repairs are independently
verified; disposition of the still-unqualified original cancel case
belongs to a separate owner decision.
