stream ready() -> Stream[Int] { yield 1 }
proc read(incoming: Stream[Int]) [] { var rows = ready(); rows = incoming; rows = ready(); for item in rows {} }
