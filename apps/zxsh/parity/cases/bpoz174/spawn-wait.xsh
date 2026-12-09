let h = spawn run sh -c "exit 3" ?
var finished = process.wait_timeout([h], 5s)?
if let f = finished {
  print "${f.index} ${f.pid == h.pid} ${f.status.shell_code()?}"
}
match process.wait_timeout([h], 0ms) {
  Ok(_) => print "unexpected"
  Err(e) => print $e.message
}
h.cancel()?
print "cancel after wait is a no-op"
let slow = spawn run sleep 5 ?
let pending = process.wait_timeout([slow], 20ms)?
print "${pending == null}"
slow.cancel(signal: "KILL", kill_after: 0ms)?
print "done"
