error E = Missing(code: Int)
pure source() -> Result[Map[Int], E] {
  let m: Map[Int] = {first: 4}
  m
}
test test_t {
  let wrapped = source()
  assert [entry.value for entry in wrapped] == [4]
}
