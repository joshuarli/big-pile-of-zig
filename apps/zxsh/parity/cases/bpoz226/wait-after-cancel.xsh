let h = spawn run /bin/sleep 2 ?
h.cancel(signal: "KILL", kill_after: 0ms)?
match wait h {
  Ok(_) => print "unexpected"
  Err(e) => print $e.message
}
