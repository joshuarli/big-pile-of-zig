proc read() [error] -> Int {
  let value: Result[Int] = Err(error.failure("refused"))
  value?
}
print before-${read()}-after
