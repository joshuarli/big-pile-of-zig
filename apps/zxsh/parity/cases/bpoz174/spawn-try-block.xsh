let captured: Result[Unit] = try {
  let child = spawn run sh -c "sleep 10" ?
  print "${child.pid > 0}"
  let missing = spawn run /nonexistent/x ?
  print "unreachable"
}
match captured {
  Err(e) => print $e.message
  Ok(_) => print "ok"
}
