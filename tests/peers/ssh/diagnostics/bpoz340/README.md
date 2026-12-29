# BPOZ-340 diagnostic-only witness

Not a production patch or a qualification claim. The exact canonical source
`344ae5366323be9289794e86c7a4d0e6cd92a680` retains the original immediate
cancellation fixture; the locked Dropbear 2026.91-r0 binary is verified
against the actual APK. The stock natural arm is unchanged. A separate
diagnostic tracer is started as the command's own parent inside a disposable
default-policy container; it uses TRACEME and only descendants reported by
fork tracing, never attaches to an external PID. No added capabilities,
seccomp relaxation, host PID access, or host accounts. If unavailable, stop
and keep the failure; do not retry with expanded privilege.

The gate holds the command child after its own successful SIGCHLD-to-default
operation, verifying the stock daemon image and caught/unblocked TERM.
The owning parent remains runnable until the existing consumer's immediate
single TERM is actually sent successfully. The tracer releases the child,
observes the sender-bound kernel delivery and passes it through unchanged.
Record handler return, actual subsequent exec, original bounded-close outcome
and positive descendant liveness. A distinct post-RxData control retains the
original single TERM and deadlines, with a separate consumer copy.

The admission tool refuses incomplete or inconsistent evidence. Local
syntax checks succeeded and synthetic parser controls accepted one constructed
complete trace and rejected nine incomplete or contradictory traces. These
controls are not evidence of an actual signal. The local environment lacks a
native container peer and refused benign own-child tracing. Only the
authorized hosted execution can supply native witness evidence. Neither
the source-level hypothesis nor failure to receive an event proves the cause.
