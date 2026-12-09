# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:185: producer calls in one list must share the stream item type.
stream nums(n: Int) -> Stream[Int] { yield n }
stream words() -> Stream[Str] { yield "a" }
for s in [nums(1), words()] { print 1 }
