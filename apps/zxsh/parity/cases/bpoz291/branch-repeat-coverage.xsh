pure choose(flag: Bool) -> Int {
  if flag {
    return 1
  } else {
    return 2
  }
}

test test_repeat {
  assert choose(true) == 1
  assert choose(true) == 1
  assert choose(false) == 2
}
