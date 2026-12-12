pure choose(flag: Bool) -> Bytes? {
  let value: Bytes? = if flag { bytes.from_text("yes") } else { null }
  value
}
assert choose(true) == bytes.from_text("yes")
assert choose(false) == null
