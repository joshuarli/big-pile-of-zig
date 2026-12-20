var attempts = 0
proc string_failure() -> Result[Int, Str] { Err("bad") }
let result = retry [0ms] {
  attempts += 1
  if attempts == 1 { let _ = string_failure()? }
  assert false
}
match result { Ok(_) => print "ok"; Err(_) => print "err" }
print $attempts
