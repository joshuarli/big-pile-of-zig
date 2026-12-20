error OnlyRows = Missing
stream read_numbers() [error] -> Stream[Int] { yield 11; yield "bad row".parse_int()? }
proc inferred_count(rows) -> Result[Int, OnlyRows] { Ok(rows.collect().len()) }
proc outer(values) { inferred_count(values) }
let _ = outer(read_numbers())
