stream rows(value = compute()) -> Stream[Int] { yield value }
proc compute(value = 3) -> Int { value }
print ${rows() |> collect()}
