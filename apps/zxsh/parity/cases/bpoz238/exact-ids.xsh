test selected {
  assert 1 + 1 == 2
}

proc verified() [error] -> Bool {
  let _ = syntax.inspect("", false)
  true
}

test refused {
  assert verified()
}

test skipped {
  test.skip("requires a fixture this case never has")
}
