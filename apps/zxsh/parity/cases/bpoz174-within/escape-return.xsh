stream numbers() -> Stream[Int] { yield 1 }
proc bad() [time, error] -> Result[Stream[Int]] {
  within 5s { return numbers() }
  fail "unreachable"
}
