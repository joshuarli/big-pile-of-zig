pure box(value) { [value] }
pure choose(flag, left, right) { if flag { left } else { right } }
let numbers = box(42)
let words = box("kept")
assert numbers == [42]
assert words == ["kept"]
assert choose(true, 42, 7) == 42
assert choose(false, "left", "right") == "right"
