proc left(value, count) {
  if count == 0 { print "left"; return value }
  right(value, count - 1)
}
proc right(value, count) {
  if count == 0 { print "right"; return value }
  left(value, count - 1)
}
let integer = left(17, 4)?
let text = right("mutual", 3)?
assert integer == 17
assert text == "mutual"
print $integer
print $text
