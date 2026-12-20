stream input() [] -> Stream[Int] { yield 1 }
proc source() [error] -> Result[Stream[Int]] { Ok(input()) }
let yes = source()? is Ok(_)
assert yes
