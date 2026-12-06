# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:229: a try block around a fallible producer's collect is a broad Result of the collected list.
stream numbers() [error] -> Stream[Int] { yield 1 }
let bad: Str = try { numbers() |> collect() }
