stream nums() [] -> Stream[Int] {
  print "made 1"
  yield 1
  print "made 2"
  yield 2
  print "made 3"
  yield 3
}
stream failing(text: Str) [error] -> Stream[Int] {
  yield 1
  let n = text.parse_int()?
  yield n
}
let got = nums() |> take(2)
print ${got.len()} ${got[1]}
let none = nums() |> take(0)
print ${none.len()}
let early = failing("x") |> take(1)
print ${early[0]}
let late = failing("x") |> take(2)
print ${late.len()}
