pure choose(flag: Bool) -> Bytes? {
  let value: Bytes? = match flag { true => bytes.from_text("yes"), false => null }
  value
}
assert choose(true) == bytes.from_text("yes")
assert choose(false) == null
