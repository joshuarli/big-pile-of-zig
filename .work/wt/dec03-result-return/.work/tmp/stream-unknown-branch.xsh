stream ready() -> Stream[Int] { yield 1 }
proc read(incoming: Stream[Int], b: Bool) [] { var rows = ready(); if b { rows = incoming }; for item in rows {} }
