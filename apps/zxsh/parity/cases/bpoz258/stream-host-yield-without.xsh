# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/lexical-effect-bounds.xsh:19-29: creating a producer whose yield reads the clock is rejected inside `without time`.
stream delayed_clock() -> Stream[Int] { yield time.now() }
without time { let pending = delayed_clock() }
