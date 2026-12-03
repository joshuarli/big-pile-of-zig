stream rows(value: Int) [] -> Stream[Int] { yield value }
let wrong: List[Str] = rows(7) |> collect()
