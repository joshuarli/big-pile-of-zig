error OnlyRows = Missing
stream read_numbers() [error] -> Stream[Int] { yield 11; yield "bad row".parse_int()? }
proc inferred_count(rows) -> Result[Int, OnlyRows] { Ok(rows.collect().len()) }
stream numbers() [] -> Stream[Int] { yield 1 }
let _ = inferred_count(read_numbers())
