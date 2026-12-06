# Origin: BPOZ-248, XSH 2c92eebef signature/methods.rs: NetJob.wait takes no arguments.
proc f(job: NetJob) [net] { let _ = job.wait(1) }
