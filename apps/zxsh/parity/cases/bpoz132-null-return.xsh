pure maybe(flag: Bool) {
  if flag { return null }
  42
}
assert maybe(true) == null
assert maybe(false) == 42
pure other(flag: Bool) { if flag { null } else { 42 } }
assert other(true) == null
assert other(false) == 42
