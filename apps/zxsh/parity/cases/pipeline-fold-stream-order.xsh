proc argument() -> Result[Int] { print "argument"; 1 }
proc initial() -> Result[Int] { print "initial"; 0 }
stream input(value: Int) -> Stream[Int] {
  defer { print "closed" }
  print "pull"
  yield value
  print "pulled twice"
  yield value
}
let active = input(argument()?) |> fold(initial()?) { |acc, item| acc + item }
assert active == 2
let empty = input(argument()?) |> take(0) |> fold(initial()?) { |acc, item| acc + item }
assert empty == 0
let partial = input(argument()?) |> take(1) |> fold(initial()?) { |acc, item| acc + item }
assert partial == 1
