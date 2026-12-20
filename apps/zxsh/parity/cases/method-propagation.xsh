pure matches(pattern: Str, value: Str) -> Bool {
  regex.compile("^" + pattern + "$").matches(value)
}
assert matches("abc", "abc")
assert ! matches("abc", "abcd")
assert path.absolute(p".").normalize() == path.absolute(p".")?.normalize()
let bad = try { regex.compile("(").matches("foo") }
assert bad is Err(_)
type Found = {kind: Str}
type Evidence = {kind: Str?}
pure pick_evidence(found: Result[Found, Str]) -> Result[Evidence?] {
  Ok(if let Ok(evidence) = found { evidence } else { null })
}
assert pick_evidence(Ok({kind: "yes"}))? == {kind: "yes"}
assert pick_evidence(Err("no"))? == null
