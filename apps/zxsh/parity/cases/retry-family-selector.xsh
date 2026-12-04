var attempts = 0
proc attempt() -> Int { attempts += 1; attempts }
proc cleanup() [io] -> Unit { print "cleaned" }
let result: Result[Unit, AssertionError] = retry [0ms] on (AssertionError) {
  defer cleanup()
  assert attempt() == 2, "retry assertion"
}
match result { Ok(_) => print "done"; Err(_) => print "unexpected" }
print $attempts

error LocalError = Failed(message: Str)
proc fail_local() [error] -> Result[Unit, LocalError] { Err(LocalError.Failed(message: "local")) }
let local = retry [0ms] on (LocalError) { fail_local()? }
match local {
  Ok(_) => print "ok"
  Err(LocalError.Failed {message}) => print $message
}
let again: Result[Unit, AssertionError] = retry [0ms] on (_) { assert false, "again" }
match again { Ok(_) => print "ok"; Err(e) => print $e.message }
