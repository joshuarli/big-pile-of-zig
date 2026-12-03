stream values() [] -> Stream[Int] { yield 1 }
pure gather(value) { collect { yield value } }
let _ = gather(value: values())
