pure fallback(input: Str?) -> Bytes? {
  let value: Bytes? = if let s = input { null } else { bytes.from_text("fallback") }
  value
}
assert fallback("text") == null
assert fallback(null) == bytes.from_text("fallback")
