var errors = 0
var cleanups = 0
proc keep(marker, value: Any, fail_cleanup: Bool) [error] -> Any {
  let _ = marker
  errdefer { errors += 1 }
  defer {
    cleanups += 1
    if fail_cleanup {
      let failure: Result[Unit, Error] = Err(error.failure("cleanup"))
      let _ = failure?
    }
  }
  return value
}
let opaque: Result[Int, Error] = Err(error.failure("opaque"))
let preserved: Result[Any, Error] = try { keep(1, opaque, false) }
let cleanup_failed: Result[Any, Error] = try { keep("marker", opaque, true) }
let expected: Result[Any, Error] = Ok(opaque)
let same = preserved == expected
print $same
let cleanup_message = match cleanup_failed {
  Err(failure) => failure.message
  Ok(_) => ""
}
print $cleanup_message
print $errors
print $cleanups
