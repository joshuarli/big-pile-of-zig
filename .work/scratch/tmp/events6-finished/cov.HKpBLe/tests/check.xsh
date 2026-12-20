test empty { |_|
}
test pass { |_|
  assert true
  assert 2 > 1
}
test fail { |_|
  assert false
  assert true
}
