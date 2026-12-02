proc read(text: Str) -> Result[Int] {
  let parsed = text.parse_int()
  parsed?
}
print read("invalid")?
