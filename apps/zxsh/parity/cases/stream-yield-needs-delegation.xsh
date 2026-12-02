stream child() [] -> Stream[Int] { yield 1 }
stream parent() [] -> Stream[Int] { yield child() }
