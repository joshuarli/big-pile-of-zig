let plan = process.command_argv(p"/does-not-exist", ["x"], p".", {}, b"", p"out", p"err")
match process.run(plan) {
  Ok(status) => { print "ok"; match status.exit_code() { Ok(c) => print "code ${c}"; Err(f) => print "exitErr ${f.message}" } }
  Err(f) => print "runErr ${f.message}"
}
