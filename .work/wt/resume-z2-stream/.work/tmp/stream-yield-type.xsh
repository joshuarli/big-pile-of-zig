stream child() [] -> Stream[Int] { yield 1 }
stream bad() [] -> Stream[Int] { yield child() }
