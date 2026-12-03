stream fallible() -> Stream[Int] { let _ = "late".parse_int()?; yield 1 }
proc no_read() [] { var rows = fallible() }
no_read()
