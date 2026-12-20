proc work() -> Result[Unit, Error] {
  let command = process.command_argv("sh", ["sh", "-c", r"kill -TERM $PPID; sleep 2"])
  let _ = time.measure(command)?
}
errdefer { eprint "cleanup" }
match work() {
  Ok(_) => print "continued"
  Err(_) => print "caught"
}
