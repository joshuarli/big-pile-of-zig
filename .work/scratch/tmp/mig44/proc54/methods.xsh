proc parsed(text: Str) { text.parse_int() }
proc cleaned(text: Str) { text.trim() }
let number = parsed("1")?
let label = cleaned(" x ")?
assert number == 1
assert label == "x"
