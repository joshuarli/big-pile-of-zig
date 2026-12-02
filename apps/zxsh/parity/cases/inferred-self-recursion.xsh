pure descend(value, count) {
  if count == 0 { value } else { descend(value, count - 1) }
}
pure depth(count) -> Int {
  if count == 0 { 0 } else { 1 + depth(count - 1) }
}
let integer = descend(42, 2)
let text = descend("demo", 3)
let steps = depth(5)
assert integer == 42
assert text == "demo"
assert steps == 5
print $integer
print $text
print $steps
