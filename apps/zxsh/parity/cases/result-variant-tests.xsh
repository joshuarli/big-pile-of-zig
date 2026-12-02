proc choose(flag: Bool) [io, error] -> Result[Int] {
  print "called"
  fail "reason" when flag
  7
}
let success = choose(false) is Ok(_)
let failure = choose(true) is Err(_)
let wrong = choose(false) is Err(_)
print $success $failure $wrong
let typed_success: Result[Int, Str] = Ok(7)
let typed_failure: Result[Int, Str] = Err("typed")
assert typed_success is Ok(_)
assert typed_failure is Err(_)
