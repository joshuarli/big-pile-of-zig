pure left(callback, remaining) {
  if remaining == 0 { callback("left") } else { right(callback, remaining - 1) }
}
pure right(callback, remaining) {
  if remaining == 0 { callback("right") } else { left(callback, remaining - 1) }
}
pure identity(value) { value }
assert left(identity, 2) == "left"
assert left(identity, 3) == "right"
print "mutual"
