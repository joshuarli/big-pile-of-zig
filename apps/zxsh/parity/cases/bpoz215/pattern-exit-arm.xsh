proc decode(input: Bytes) [process, error] -> Str {
  let text = if let Ok(value) = input.utf8() { value } else { exit 7 }
  text + "!"
}
proc main(...argv: List[Str]) [process, error] {
  let input = if argv.is_empty() { b"abc" } else { b"\xff" }
  assert decode(input) == "abc!"
}
