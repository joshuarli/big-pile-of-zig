stream ready() -> Stream[Int] { yield 1 }
proc read(incoming: Stream[Int]) [] { var rows = ready(); rows = incoming; for item in rows {} }
