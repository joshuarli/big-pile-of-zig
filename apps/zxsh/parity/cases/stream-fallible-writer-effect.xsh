stream ready() -> Stream[Int] { yield 1 }
stream fallible() -> Stream[Int] { let _ = "late".parse_int()?; yield 1 }
proc read() [] { var rows = ready(); rows = fallible(); for item in rows {} }
