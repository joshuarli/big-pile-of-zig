error Read = Missing | Invalid
pure read(value: Str?) -> Result[Int] {
  Err(if let text = value { Read.Invalid(text) } else { Read.Missing("missing") })
}
assert read(null) is Err(Read.Missing)
assert read("invalid") is Err(Read.Invalid)
