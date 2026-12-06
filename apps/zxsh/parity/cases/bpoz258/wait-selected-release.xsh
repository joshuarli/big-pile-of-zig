# Origin: BPOZ-258, XSH 2c92eebef src/sema/check/resource.rs:800 and tests/xsh/resource-ownership.xsh:613-614: a one-element list literal passed to wait_any or wait_ready releases that local.
let child = spawn run true ?
let _ = process.wait_any([child])?
let _ = child.pid
let other = spawn run true ?
let _ = process.wait_ready([other])?
let _ = other.pid
let a = spawn run true ?
let b = spawn run true ?
let _ = process.wait_any([a, b])?
let _ = a.pid
