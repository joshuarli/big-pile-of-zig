# BPOZ-337 actual key ownership repair; residual peer behavior

[Run 52241249949](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52241249949),
job 161551011520, exact source a8c144c8, one-off proof 3787429f.
Result archive 18027753890 (3652 bytes), SHA-256
`c96302a59eb2676d487de00577942214cac47097bc86453952ae7bc9c9218269`,
was downloaded and independently checked.

On the exact actual regular Dropbear image
`sha256:49cae7faa6fa669bf1c6072b40c5a9ee8a7bde6a1e12ae98385951e2748400ea`,
the original Docker root keygen generated public UID0/mode0600, unreadable
by the ordinary runner. Repaired keygen generated both files under host
UID1001/mode0600, public readable. Strictly verified host key, authorized
user key accepted and command executed; wrong generated key refused;
server offered only publickey, not password. No account change. The
existing real peer suite moved from pass6/fail3/skip0 to pass8/fail0/skip1:
both prior handshake/exec failures gone, wrong-host-key rejection retained.
Dropbear cancellation is now the existing explicit protocol skip (one TERM
and bounded close ignored), **not a pass**. OpenSSH four and malformed
KEXINIT remained pass.

Rekey generated both private/public pairs UID1001/mode0600; OpenSSH
client/peer and regular Dropbear client rekey pass, special Dropbear
peer-initiated rekey fails `EarlyEndSession` in AuthRsp before a
channel. Overall rekey pass3/fail1 and workflow red.

The special test harness bypasses the same working entrypoint, authenticating
root directly against the host-owned bind-mounted `/keys` via `-D /keys`.
Pinned short-threshold donor 2025.88's
[svr-authpubkey.c](https://github.com/mkj/dropbear/blob/DROPBEAR_2025.88/src/svr-authpubkey.c#L575-L603)
rejects path components whose owner is neither authenticating user nor
root, even when file contents and key are correct. The ordinary entrypoint
copies only the authorized public key into the isolated root-owned .ssh
directory and has actual successful authentication. This next narrow
fixture candidate uses that same entrypoint for the special image,
accepting only its two known host-key filenames. It retains the exact
special host key, port, pinned source and 64KiB rekey threshold. No
`-D /keys`, no host ownership change, no permission weakening, no account
or authentication change. Both scripts pass shell syntax; actual rekey
qualification remains pending.

Cancellation is separate from key ownership and special rekey admission.
Upstream 2026.91 implementation
[svr-chansession.c](https://github.com/mkj/dropbear/blob/DROPBEAR_2026.91/src/svr-chansession.c#L427-L474)
supports the protocol signal request but refuses in specific build/command
states (no child PID, forced command, multiuser without privilege dropping);
the tagged default enables privilege dropping for multiuser.
Its
[common-channel.c](https://github.com/mkj/dropbear/blob/DROPBEAR_2026.91/src/common-channel.c#L275-L316)
does not answer a received close until the session child has exited.
The actual client sends one no-reply TERM after exec request acknowledgment,
then bounded close; no actual remote signal receipt is observed. The
available Alpine 2026.91 APKBUILD does not explicitly disable the default
signal configuration, but not every actual package flag is independently
proven. The observed skip is consistent with a live remote child after a
refused/dropped signal. It is not yet known whether peer configuration, an
exec-readiness race, shell behavior or another defect accounts for it.
A separate diagnostic should retain the original cancellation scenario and
observe remote shell readiness and response; do not convert an unsupported
peer behavior into a false pass. This fixture source does not change any
cancel expectation or result.
