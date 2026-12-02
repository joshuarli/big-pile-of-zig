pure left(callback, remaining) {
  if remaining == 0 { callback(42) } else { right(callback, remaining - 1) }
}
pure right(callback, remaining) {
  if remaining == 0 { callback("right") } else { left(callback, remaining - 1) }
}
pure identity(value) { value }
print left(identity, 2)
