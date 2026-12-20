pure foo(x: Int) -> Int {
  x + 1
}
test pass { |_|
  let n = foo(1)
  assert n == 2
}
test skip { |_| test.skip("why") }
