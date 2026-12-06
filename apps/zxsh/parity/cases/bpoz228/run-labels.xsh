proc run_it() -> Result[Unit] {
  ctx "command context" { run false }
  Ok()
}
match run_it() { Ok(_) => print "ok"; Err(failure) => print $failure.message }
