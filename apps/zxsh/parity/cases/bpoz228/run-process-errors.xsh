proc missing() -> Result[Str] {
  let output = run.text bpoz228-missing-executable
  Ok(output)
}

proc invalid() -> Result[Str] {
  let output = run.text sh -c "printf '\\377'"
  Ok(output)
}

proc rejected() -> Result[Unit] {
  run --accept=[2] false
  Ok()
}

match missing() {
  Ok(_) => print "unreachable"
  Err(failure) => print $failure.message
}
match invalid() {
  Ok(_) => print "unreachable"
  Err(failure) => print $failure.message
}
match rejected() {
  Ok(_) => print "unreachable"
  Err(failure) => print $failure.message
}
