error OnlyRows = Missing
stream read_numbers() [error] -> Stream[Int] { yield 11; yield "bad row".parse_int()? }
proc inferred_count(rows) -> Result[Int, OnlyRows] { Ok((rows |> collect).len()) }
let _ = inferred_count(read_numbers())
