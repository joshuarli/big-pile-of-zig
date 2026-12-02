pure walk(callback, remaining) {
  if remaining == 0 { callback("end") } else { walk(callback, remaining - 1) }
}
pure count(value: Int) -> Int { value }
print walk(count, 3)
