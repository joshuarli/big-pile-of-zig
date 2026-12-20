proc apply() -> Result[Unit, Error] {
  let result = run.capture --text --timeout=5s /bin/sh -c "kill -TERM \$PPID; sleep 2"
  print ("returned")
  Ok(())
}
proc main_job() -> Result[Unit, Error] {
  defer { print "cleanup" }
  let execution = try { apply()? }
  if execution is Err(_) { print "recovered" }
  print "continued"
  Ok(())
}
main_job()?
