pure from_if(flag: Bool) -> Bytes? {
  let value: Bytes? = if flag { bytes.from_text("if") } else { null }
  value
}
pure from_match(input: Int) -> Bytes? {
  let value: Bytes? = match input {
    0 => null
    else => bytes.from_text("match")
  }
  value
}
print (from_if(false) == null)
print (from_if(true) == bytes.from_text("if"))
print (from_match(0) == null)
print (from_match(1) == bytes.from_text("match"))
