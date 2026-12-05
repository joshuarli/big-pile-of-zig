stream numbers() -> Stream[Int] { yield 1 }
proc replace() [time, error] {
  var saved = numbers()
  within 5s { saved = numbers() }
}
