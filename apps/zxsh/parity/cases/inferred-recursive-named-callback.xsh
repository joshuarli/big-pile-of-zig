pure left(action, other, value, count) {
  if count == 0 { action(value) } else { right(action, other, value, count - 1) }
}
pure right(action, other, value, count) {
  if count == 0 { other(payload: value) } else { left(action, other, value, count - 1) }
}
pure integer(value: Int) -> Int { value + 1 }
pure integer_other(payload: Int) -> Int { payload + 2 }
pure text(value: Str) -> Str { value + "!" }
pure text_other(payload: Str) -> Str { payload + "?" }
assert left(integer, integer_other, 41, 2) == 42
assert right(text, text_other, "demo", 2) == "demo?"
