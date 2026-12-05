let child = spawn run /usr/bin/true ?
let _ = wait child?
child.cancel(signal: if child.pid > 0 { "TERM" } else { "TERM" }, kill_after: 0ms)?
