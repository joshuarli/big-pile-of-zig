pure matches(pattern: Str, value: Str) -> Bool {
  regex.compile("^" + pattern + "$").matches(value)
}
assert matches("abc", "abc")
assert ! matches("abc", "abcd")
assert path.absolute(p".").normalize() == path.absolute(p".")?.normalize()
let bad = try { regex.compile("(").matches("foo") }
assert bad is Err(_)
