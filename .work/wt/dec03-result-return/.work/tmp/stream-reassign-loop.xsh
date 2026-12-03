stream ready() -> Stream[Int] { yield 1 }
proc read() [] { var rows = ready(); for n in rows { rows = ready() } }
read()
