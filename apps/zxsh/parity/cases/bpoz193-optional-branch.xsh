pure missing(input: Str?) -> Bool {
  let value: Bytes? = if let s = input { bytes.from_text(s) } else { null }
  value == null
}
pure choose(flag: Bool) -> Str? {
  let value: Str? = if flag { "yes" } else { null }
  value
}
assert missing(null)
assert !missing("text")
assert choose(true) == "yes"
assert choose(false) == null
pure selected(code: Int) -> Int? {
  let value: Int? = match code { 0 => null; else => 42 }
  value
}
assert selected(0) == null
assert selected(1) == 42
