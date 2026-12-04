error MessageError = Failed(message: Str)
proc message() [error, io] -> Result[Str, MessageError] {
  print "message"
  Err(MessageError.Failed(message: "message failure"))
}
proc cleanup() [io] { print "cleaned" }
proc run_it(ok: Bool) [error, io] -> Int {
  let success: Result[Unit, Error] = try { assert true, message()? }
  let failure: Result[Unit, Error] = try {
    defer cleanup()
    assert ok, message()?
  }
  match success { Ok(_) => print "passed"; Err(_) => print "unexpected" }
  match failure {
    Err(MessageError.Failed {message}) => print $message
    Err(AssertionError.Failed {message}) => print f"unexpected assertion: {message}"
    else => print "unexpected"
  }
  3
}
print ${run_it(false)}
