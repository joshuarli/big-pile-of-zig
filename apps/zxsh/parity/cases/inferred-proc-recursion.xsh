proc descend(value, count) {
  if count == 0 { return value }
  descend(value, count - 1)
}
let integer = descend(42, 2)?
let text = descend("demo", 3)?
assert integer == 42
assert text == "demo"
print $integer
print $text
error Stored = Bad(message: Str)
pure inner_ok() -> Result[Int, Stored] { Ok(7) }
pure inner_error() -> Result[Int, Stored] { Err(Stored.Bad("stored")) }
let success = descend(inner_ok(), 2)?
let failure = descend(inner_error(), 2)?
match success {
  Ok(value) => print f"ok={value}"
  Err(Stored.Bad {message}) => print f"unexpected={message}"
}
match failure {
  Ok(value) => print f"unexpected={value}"
  Err(Stored.Bad {message}) => print f"error={message}"
}
