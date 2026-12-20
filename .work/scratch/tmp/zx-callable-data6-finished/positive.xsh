error OnlyRows = Missing
stream numbers() [] -> Stream[Int] { yield 11 }
stream failing() [error] -> Stream[Int] { yield 11; yield "bad row".parse_int()? }
proc narrow(rows) -> Result[Int, OnlyRows] { Ok(rows.collect().len()) }
proc broad(rows) -> Result[Int, Error] { Ok(rows.collect().len()) }
let count = narrow([6, 8, 9]) ?? 0
assert count == 3
assert broad(numbers())? == 1
assert broad(failing()) is Err(_)
