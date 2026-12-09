proc run_it() -> Result[Unit] {
  let _ = run.status --accept=[0] bpoz228-missing-executable
  print "ran"
  Ok()
}
match run_it() { Ok(_) => print "ok"; Err(failure) => print $failure.message }
