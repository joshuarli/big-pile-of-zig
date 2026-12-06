# Origin: BPOZ-248, XSH 2c92eebef managed_resource.rs: NetJob methods carry the net effect, so a pure function cannot cancel one.
pure f(job: NetJob) -> Bool { job.cancel() is Ok(_) }
