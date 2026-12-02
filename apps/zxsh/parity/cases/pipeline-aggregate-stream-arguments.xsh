var evaluation = 0
var closed = 0

proc argument(value: Int) -> Result[Int] {
  evaluation = evaluation * 10 + value
  Ok(value)
}

stream values(first: Int, second: Int) -> Stream[Int] {
  defer { closed += 1 }
  evaluation = evaluation * 10 + 8
  yield first
  yield second
}

let sum = values(argument(2)?, argument(3)?) |> sum()
assert sum == 5
assert evaluation == 238 and closed == 1
let minimum = values(argument(5)?, argument(1)?) |> min()?
assert minimum == 1
assert evaluation == 238518 and closed == 2
