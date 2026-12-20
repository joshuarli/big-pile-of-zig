stream rows() [] -> Stream[Int] { yield 1; yield 2 }
let n: UInt = 1
let head = rows() |> take(n) |> collect()
assert head == [1]
