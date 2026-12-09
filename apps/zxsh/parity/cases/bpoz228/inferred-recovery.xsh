let captured = try { run false }
let caught: Result[Unit, ProcessError] = captured
match caught { Err(failure) => print $failure.message; Ok(_) => print "unreachable" }

let retried = retry [0ms] {
  print "attempt"
  run false
}
let exhausted: Result[Unit, ProcessError] = retried
match exhausted { Err(failure) => print $failure.message; Ok(_) => print "unreachable" }
