stream numbers(first: UInt) -> Stream[Int] {
  yield first + 1
}
var argument = -1
let total = numbers(argument) |> sum()
print $total
