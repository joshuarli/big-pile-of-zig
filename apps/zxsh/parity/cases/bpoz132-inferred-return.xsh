pure answer(value: Int) { value + 1 }
pure choose(flag: Bool) {
  if flag { return 42 }
  7
}
assert answer(2) == 3
assert choose(true) == 42
assert choose(false) == 7
