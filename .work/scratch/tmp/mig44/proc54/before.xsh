proc parsed(text: Str) -> Result[Int] {
  text.parse_int()
}

let total = parsed("1")?
assert total == 1
