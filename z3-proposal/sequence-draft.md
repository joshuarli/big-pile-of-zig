# Draft Z3 sequence

Status: scratch only. Do not open Z3 or file its consumer tickets before the Z2 gate closes.

| Order | Ticket or proposed slice | Unchanged consumer and acceptance |
| --- | --- | --- |
| 1 | BPOZ-168: symlinked import identity | A pinned paired case imports one module through its physical spelling and a symlink. Preserve the enum and error-family identities and the distinct-module controls. |
| 2 | BPOZ-169: generic argument nesting | Match the pinned checked-argument walk boundary. A live result just below the limit still passes. |
| 3 | BPOZ-170: parity receipt provenance | A receipt identifies the exact source tree and test manifests that qualify the recorded binary, or a gate rejects receipts without that evidence. |
| 4 | Existing BPOZ-103: capture overflow and process policy | Keep the existing XSH-witnessed unbounded-writer, timeout, and `ENOEXEC` acceptance. Do not duplicate the ticket. |
| 5 | Launch, stream redirection, and checked output | Use `core/tests/test-tr.xsh` (15 native IDs, none matched) as the first redirection consumer. Keep the earlier owner-authorized `echo` consumer and `true`/`false` status controls. `echo` has 10 native matches and paired output/version matches; verify its separate checked-write/flush failure condition rather than infer it. |
| 6 | Scoped directories and environments | `core/tests/test-pwd.xsh` (3 IDs, none matched) checks the actual directory, logical directory, and failure from a deleted directory. The moved `cd` and `env` fixtures stay in the same closing set. |
| 7 | Applet filesystem and descriptor ownership | `core/tests/test-bb-cat.xsh` and `core/tests/test-bb-head.xsh` (9 IDs, none matched) share unchanged `support.uu`; check raw descriptor I/O and file and stdin combinations without distorting that helper. |
| 8 | Deadlines, cancellation, and cleanup | `core/tests/test-timeout.xsh`, `tests/xsh/par-map-stop.xsh`, and `tests/xsh/error-resource-ownership.xsh` (42 IDs, none matched). Check child status, shutdown, and resource cleanup in the unchanged consumers. |

The order is a proposal. Recheck dependencies before filing. Pick additional slices from the closing frontier under the roadmap rule. Files whose unchanged tests require raw `xsht trace` or network jobs remain Z5 or Z4 candidates; do not count them as Z3 passes. Under the current scope, `sugar-conditionals.xsh` would be a concrete trigger for the blocked BPOZ-136 only after the owner opens Z3.
