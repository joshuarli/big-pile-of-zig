error Failure = Rejected(message: Str, code: UInt) | Default
proc observed(label: Str, value: Int) [io] -> Int { print $label; value }
proc make(payload, count: Int) [io] -> Result[Unit, Failure] {
  let _ = payload
  Err(Failure.Rejected(code: observed("code", count), message: { print "message"; "failed" }))
}
proc positional(count: Int) -> Result[Unit, Failure] { Err(.Rejected("positional", count)) }
match make(7, 3) { Err(Failure.Rejected {message, code}) => print $message $code; else => print "other" }
match positional(4) { Err(Failure.Rejected {message, code}) => print $message $code; else => print "other" }
error Failed = Rejected(errno: UInt)
proc rejected() -> Result[Unit] { Err(Failed.Rejected(5)) }
match rejected() { Err(error) => print ${error.errno ?? 99}; else => print "other" }
