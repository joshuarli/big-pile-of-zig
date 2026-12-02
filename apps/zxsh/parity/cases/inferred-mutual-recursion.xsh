pure left(value, count) {
  if count == 0 { value } else { right(value, count - 1) }
}
pure right(value, count) {
  if count == 0 { value } else { left(value, count - 1) }
}
let integer = left(17, 4)
let text = right("mutual", 3)
assert integer == 17
assert text == "mutual"
print $integer
print $text
pure first(value, count) {
  if count == 0 { value } else { second(value, count - 1) }
}
pure second(value, count) {
  if count == 0 { value } else { if count == 1 { first(value, 0) } else { third(value, count - 1) } }
}
pure third(value, count) {
  if count == 0 { value } else { first(value, count - 1) }
}
let triple = third("three", 7)
assert triple == "three"
print $triple
