error Read = Missing | Invalid
pure missing() -> Read { .Missing("missing") }
pure invalid(message: Str) -> Read { .Invalid(message) }
pure read(absent: Bool) -> Result[Int] {
  Err(if absent { missing() } else { invalid("invalid") })
}
pure parse(input: Str?) -> Result[Int] {
  Err(if let text = input { Read.Invalid(text) } else { missing() })
}
let saved = read(true)
assert read(false) is Err(Read.Invalid)
assert saved is Err(Read.Missing)
if let Err(failure) = saved { assert failure.message == "missing" } else { assert false }
assert parse(null) is Err(Read.Missing)
assert parse("invalid") is Err(Read.Invalid)

