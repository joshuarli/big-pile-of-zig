proc cleanup() [io] { print "cleaned" }
proc message() [error] -> Str { let value = "bad".parse_int()?; f"{value}" }
let result: Result[Unit] = retry [] {
  defer cleanup()
  assert false, message()
}
match result {
  Ok(_) => { print "unexpected" }
  Err(error) => { print $error.message }
}
var calls = 0
proc flaky() [error] -> Int {
  calls += 1
  let value = (if calls < 3 { "x" } else { "5" }).parse_int()?
  value
}
let settled = retry [0ms, 0ms] { flaky() }
print ${settled?} $calls
