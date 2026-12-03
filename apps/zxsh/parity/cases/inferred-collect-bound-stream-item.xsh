stream values() [] -> Stream[Int] { yield 1 }
pure gather(value) { collect { yield value } }
let cursor = values()
let _ = gather(cursor)
