stream rows() -> Stream[Int] {
  defer {
    let xs = [1, 2] |> par-map(jobs: 2) { |x| x + 1 }
    assert xs == [2, 3]
  }
  yield 1
}
for value in rows() { print $value }
