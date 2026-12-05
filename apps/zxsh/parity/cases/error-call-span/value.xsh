proc read() [error] -> Int {
  let value: Result[Int] = Err(error.failure("refused"))
  value?
}
let answer = read()
print $answer
