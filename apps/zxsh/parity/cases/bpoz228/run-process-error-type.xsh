proc execute() -> Result[Unit, ProcessError] {
  run false
}
let result: Result[Unit, ProcessError] = execute()
match result {
  Ok(_) => print "unreachable"
  Err(failure) => print $failure.message
}
