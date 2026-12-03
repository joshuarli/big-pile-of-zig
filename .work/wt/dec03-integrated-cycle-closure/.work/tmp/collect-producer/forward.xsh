stream values() [] -> Stream[Int] { yield 1 }
pure gather(value) { collect { yield value } }
pure wrap(x) { gather(x) }
let _ = wrap(values())
