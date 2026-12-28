pure choose(flag: Bool) -> Int {
  if flag {
    return 1
  } else {
    return 2
  }
}

test test_true { assert choose(true) == 1 }
test test_false { assert choose(false) == 2 }
