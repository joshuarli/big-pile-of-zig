error LookupError = Bad(item: Int)
pure fail() -> Result[Int, LookupError] { Err(LookupError.Bad(7)) }

let outcome = try {
  defer { print "cleanup ran" }
  fail()?
}
match outcome {
  Err(LookupError.Bad {item: 7}) => print "retained payload"
  else => print "missing payload"
}
