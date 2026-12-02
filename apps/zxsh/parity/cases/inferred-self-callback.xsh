pure walk(callback, remaining) {
  if remaining == 0 { callback("end") } else { walk(callback, remaining - 1) }
}
pure identity(value) { value }
pure length(value: Str) -> Int { value.byte_len() }
assert walk(identity, 3) == "end"
assert walk(length, 2) == 3
print "end"
