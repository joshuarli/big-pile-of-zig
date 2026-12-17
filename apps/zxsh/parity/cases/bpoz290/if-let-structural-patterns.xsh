error WireError = Invalid(type: Str, in: Int) | Other
error Reject = TooLarge(limit: Int) | Unknown
type Entry = {type: Str, in: Int}

let failure = WireError.Invalid(type: "bad", in: 3)
if let .Invalid {type: kind, in: number} = failure {
  assert kind == "bad"
  assert number == 3
} else {
  assert false, "expected wire error"
}

let other: WireError = WireError.Other()
if let .Invalid {type: kind, in: number} = other {
  assert false, "wrong variant must not match"
} else {
  assert true
}

let entry = Entry("file", 2)
if let {type: kind, in: number} = entry {
  assert kind == "file"
  assert number == 2
} else {
  assert false, "expected entry"
}

proc decode(ok: Bool) -> Result[Int, WireError] {
  if ok { return Ok(1) }
  Err(WireError.Invalid(type: "x", in: 4))
}
if let Err(WireError.Invalid {type: kind, in: number}) = decode(false) {
  assert kind == "x"
  assert number == 4
} else {
  assert false, "expected qualified error"
}

proc reject() -> Result[Int, Reject] {
  Err(.Unknown())
}
if let Err(Reject.Unknown) = reject() {
  print "unknown"
} else {
  assert false, "expected fieldless error"
}
let fieldless: Reject = .Unknown()
if let .Unknown = fieldless {
  print "direct unknown"
} else {
  assert false, "expected direct fieldless error"
}
print "ok"
