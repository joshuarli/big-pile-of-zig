var attempts = 0
proc untyped() -> Result[Int] { Err(error.failure("untyped")) }
proc string_fail() -> Result[Int, Str] { Err("string") }
let result = retry [0ms, 0ms] {
  attempts += 1
  if attempts == 1 { let _ = string_fail()? }
  let _ = untyped()?
}
match result {
  Err(failure) => print $failure
  Ok(_) => print "ok"
}
print $attempts
