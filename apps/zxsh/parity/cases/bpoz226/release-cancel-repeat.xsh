let child = spawn run /usr/bin/true ?
let _ = wait child?
assert child.cancel(kill_after: 0ms) == Ok()
