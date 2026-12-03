proc message() [error] -> Str {
  let value = "bad".parse_int()?
  f"{value}"
}
let result: Result[Unit] = try {
  assert false, message()
}
match result {
  Ok(_) => { print "unexpected" }
  Err(failure) => { print $failure.message }
}
