error E = Missing(code: Int)
pure good() -> Result[Map[Int], E] {
  let m: Map[Int] = {first: 4}
  m
}
pure bad() -> Result[Map[Int], E] { Err(.Missing(code: 7)) }
pure badint() -> Result[Int, E] { Err(.Missing(code: 8)) }
test test_good {
  let wrapped = good()
  assert [entry.value for entry in wrapped] == [4]
}
test test_bad {
  let wrapped = bad()
  assert [entry.value for entry in wrapped] == [4]
}
test test_unwrap {
  let v = badint()?
  assert v == 1
}
test test_after {
  defer { print "cleanup" }
  let v = badint()?
}
