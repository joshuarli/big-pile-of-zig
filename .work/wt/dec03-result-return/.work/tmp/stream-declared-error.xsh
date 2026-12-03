stream ready() -> Stream[Int] { yield 1 }
stream declared() [error] -> Stream[Int] { yield 2 }
proc read() [] { var rows = ready(); rows = declared(); for n in rows {} }
