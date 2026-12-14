error Problem = Missing(message: Str)
proc read(text: Str) [error] -> Result[Int, Problem] {
  let parsed = text.parse_int() ?? { |_| fail .Missing("bad") }
  Ok(parsed)
}
assert read("oops") is Err(_)
assert read("7")? == 7
