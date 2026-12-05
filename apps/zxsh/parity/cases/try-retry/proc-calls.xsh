proc risky(text: Str) [error] -> Int {
  let value = text.parse_int()?
  value * 2
}
proc note(text: Str) [io] { print f"note {text}" }
let good = try {
  note("start")
  let doubled = risky("4")
  if risky("1") > 1 { note("big") }
  let items = [risky("2"), risky("3")]
  f"{doubled} {items.len()} {risky("5")}"
}
print ${good?}
let bad = try {
  note("before")
  let value = risky("oops")
  note("after")
  value
}
match bad {
  Ok(value) => print f"ok {value}"
  Err(error) => print f"caught {error.message}"
}
