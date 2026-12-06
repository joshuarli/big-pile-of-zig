# Origin: BPOZ-258, XSH 2c92eebef module_process.rs and tests/xsh/resource-ownership.xsh:411-412,613-614: process.wait_any returns the first finished child and wait_ready every child finished by then; both consume what they report.
let quick = spawn run true ?
let slow = spawn run sleep 5 ?
let ready = process.wait_ready([quick, slow])?
print ready.len()
print f"{ready[0].index}"
print (ready[0].pid == quick.pid)
print f"{ready[0].status.ok}"
print (process.wait_any([quick]) is Err(_))
let failing = spawn run false ?
let first = process.wait_any([slow, failing])
print (first is Err(_))
slow.cancel(kill_after: 0ms)?
let a = spawn run sleep 0.2 ?
let b = spawn run true ?
let selected = process.wait_any([a, b])?
print $selected.index
let rest = process.wait_ready([a])?
print f"{rest[0].index}"
