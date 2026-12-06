# Origin: BPOZ-248, XSH 2c92eebef signature/methods.rs: NetJob has only wait and cancel.
proc f(job: NetJob) [net] { let _ = job.poll() }
