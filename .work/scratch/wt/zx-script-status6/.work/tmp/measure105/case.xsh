proc work() -> Result[Unit, Error] {
  let command = process.command_argv("sh", ["sh", "-c", r"mkfifo ready && echo $ >child.pid && kill -TERM $PPID && read line <ready"], timeout: 10s)
  tempdir root {
    let _ = time.measure(command)?
  }
}
errdefer { eprint "cleanup" }
proc caller() -> Result[Unit, Error] {
  let attempt = try { work()? }
  let _ = attempt ?? { |cause| fail cause.message }
}
match caller() {
  Ok(_) => print "continued"
  Err(_) => print "caught"
}
