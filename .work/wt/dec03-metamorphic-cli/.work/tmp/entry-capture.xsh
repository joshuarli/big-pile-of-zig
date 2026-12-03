stream rows() [] -> Stream[Int] { yield 1 }
let source = rows()
proc use() [io] { for item in source { print $item } }
