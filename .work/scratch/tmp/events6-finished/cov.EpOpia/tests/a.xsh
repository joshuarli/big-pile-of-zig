pure foo(x: Int) -> Int {
  return x + 1
}
test pass { |_|
  let n = foo(1)
  assert n == 2
}
test skip { |_|
  test.skip("why")
}
test bad { |_|
  let v = 3

  assert false
  assert v == 3
}
