proc parsed(text: Str) {
  text.parse_int()
}

let total = parsed("1")?
assert total == 1
