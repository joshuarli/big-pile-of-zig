# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:73-80 and src/sema/check/expr.rs fixed_field_type: an unknown field of FsLock or ProcessHandle is check.unknown-field.
proc a(h: ProcessHandle) { let _ = h.foo }
proc d(l: FsLock) { let _ = l.foo }
proc g(lock: FsLock) { let _ = lock.id }
proc f(l: FsLock) { let _ = l.path }
