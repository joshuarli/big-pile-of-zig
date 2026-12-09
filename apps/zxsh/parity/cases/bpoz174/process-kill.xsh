match process.kill(999999, "TERM") {
  Ok(_) => print "unexpected"
  Err(e) => print "${e.message} ${e.errno ?? -1}"
}
test.error_kind(process.kill(999999, signal: "0"), "process-missing")
match process.kill_group(999999, "TERM") {
  Ok(_) => print "unexpected"
  Err(e) => print "${e.message} ${e.errno ?? -1}"
}
match process.kill(999999, "BOGUS") {
  Ok(_) => print "unexpected"
  Err(e) => print $e.message
}
let h = spawn run sleep 5 ?
process.kill(h.pid, signal: "0")?
process.kill(h.pid, "TERM")?
let finished = process.wait_timeout([h], 5s)?
if let f = finished {
  print "${f.status.shell_code()?}"
}
print "${process.current_pid()? > 0}"
