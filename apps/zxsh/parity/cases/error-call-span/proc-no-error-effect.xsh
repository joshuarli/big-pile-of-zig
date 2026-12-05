proc read() [] -> Int {
  let value: Result[Int] = Err(error.failure("refused"))
  value?
}
read()
