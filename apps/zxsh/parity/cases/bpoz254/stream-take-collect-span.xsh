stream failing(text: Str) [error] -> Stream[Int] {
  yield 1
  let n = text.parse_int()?
  yield n
}
let late = failing("x") |> take(2) |> collect()
print ${late.len()}
