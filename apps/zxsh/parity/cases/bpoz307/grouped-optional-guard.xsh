pure both(text: Str) -> Result[Str?] {
  fail "bad text" when text == "bad"
  Ok(if text == "" { null } else { text })
}

pure after_both(text: Str) -> Result[Str?] {
  let upper = (both(text)?)?.upper()
  Ok(upper)
}

proc main() [error] {
  let present = after_both("ab")?
  let empty = after_both("")?
  print f"{present ?? ""} {empty == null}"
  let nested: Result[Str?] = Ok(" label ")
  let trimmed = (nested?)?.trim() ?? "default"
  print f"{trimmed}"
}
