test selected {
  assert 1 + 1 == 2
}

proc verified() [error] -> Bool {
  let _ = {a: map.empty()}
  true
}

test refused {
  assert verified()
}

test skipped {
  test.skip("requires a fixture this case never has")
}
