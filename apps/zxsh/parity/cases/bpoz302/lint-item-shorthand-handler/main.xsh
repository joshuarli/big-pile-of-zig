error ParseFailure = Refused

proc parse(text: Str) -> Result[Int, ParseFailure] {
  let value = text.parse_int() ?? { |failure|
    fail .Refused(failure.message)
  }
  Ok(value)
}

let value = "bad".parse_int() ?? { |failure| failure.message.byte_len() }
assert value > 0
