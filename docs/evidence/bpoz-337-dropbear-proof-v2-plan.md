# BPOZ-337 second proof: special rekey and readiness discriminator

Exact source `5e7192ae1b5203f2fb20580f9f5501bed1e57e98`, v1 outcome preserved
in its source branch evidence. The first proof empirically established
old uid0/0600 unreadable vs new uid1001/0600 readable on same actual
image; key-only positive/negative controls pass, peer handshake/exec
pass, original Dropbear cancel remains an explicit skip, three rekey
cases pass and the special peer-initiated rekey failed before auth.

The second one-job proof repeats the exact original peer inventory
and the same-image key ownership/admission controls against the new
source, then the existing four rekey cases. The special peer now uses
the normal secure entrypoint with its fixed alternate host-key name,
not the prior host-owned authorization path; the donor, threshold,
host key and key-only policy remain. Before the original harness
cleanup, additive observations collect redacted daemon logs and
process names. The special rekey daemon's actual image identity and
internal root-owned .ssh directory/authorized_keys modes are checked.

An additional, diagnostic-only consumer variant is built **after** the
original nine cases finish. Its existing cancel command, TERM request,
cleanup sequence and deadlines are unchanged. Only the separately
named `dropbear-ready` control waits for actual first RxData before
the same TERM request. Its raw result, readiness marker, daemon and
process observations are separate; a pass does not replace original
cancel skip/failure. A missing marker or a second explicit skip remains
inconclusive/not qualified. Source files are restored immediately after
each observation/build and the expected isolated changes checked.
No extra timeout, account mutation, password credential, broader
permission or skip-as-pass.

Workflow YAML/Bash/embedded Python parse checked; exact original
peer and new rekey script mock injection was additive-only, shell
syntax checked, diagnostic consumer edits matched all six unique
source anchors. The workflow remains inert until root activates the
same one-job ref at the exact staged head when runner capacity permits.
