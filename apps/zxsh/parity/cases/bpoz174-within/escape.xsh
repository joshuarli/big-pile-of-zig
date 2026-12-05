stream numbers() -> Stream[Int] { yield 1 }
let result = within 5s { numbers() }
