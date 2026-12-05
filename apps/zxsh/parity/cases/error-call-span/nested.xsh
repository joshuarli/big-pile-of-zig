proc inner() [error] -> Int {
  let value: Result[Int] = Err(error.failure("refused"))
  value?
}
proc outer() [error] -> Int {
  inner()
}
outer()
