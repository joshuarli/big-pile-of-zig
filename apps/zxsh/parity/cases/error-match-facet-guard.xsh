error Failure = Missing(source: Str) : NotFound | Other
let value: Failure = .Other()
match value {
  is NotFound if false => print "missing"
  Failure.Other => print "other"
}
