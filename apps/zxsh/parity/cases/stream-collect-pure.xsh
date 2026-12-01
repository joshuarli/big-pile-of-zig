stream rows() [] -> Stream[Int] { yield 1 }
pure read() -> List[Int] { rows() |> collect() }
