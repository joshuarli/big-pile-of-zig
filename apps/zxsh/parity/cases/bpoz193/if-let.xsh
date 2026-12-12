pure missing(input: Str?) -> Bool {
  let value: Bytes? = if let s = input { bytes.from_text(s) } else { null }
  value == null
}
assert missing(null)
assert !missing("text")
