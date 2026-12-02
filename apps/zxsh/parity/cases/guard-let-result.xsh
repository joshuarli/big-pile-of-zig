proc choose(found: Bool) -> Result[Str] {
  if !found { fail "absent" }
  "kept"
}
proc read(found: Bool) -> Str {
  guard let value = choose(found) else { return "fallback" }
  value
}
assert read(true) == "kept"
assert read(false) == "fallback"
