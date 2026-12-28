pure measured(value: Int) -> Int {
  let next = value + 1
  return next
}

pure unmeasured(value: Int) -> Int {
  value + 2
}

test test_measured {
  assert measured(2) == 3
}

test test_assert_only {
  assert true
}
