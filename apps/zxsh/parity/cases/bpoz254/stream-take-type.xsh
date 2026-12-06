stream nums() [] -> Stream[Int] {
  yield 1
  yield 2
  yield 3
}
let got = nums() |> take(2)
let n: Int = got
