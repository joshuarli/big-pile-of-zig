stream numbers() -> Stream[Int] { yield 1 }
proc source() [error] -> Result[Stream[Int]] { Ok(numbers()) }
let result = within 5s { source() }
