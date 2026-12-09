proc read() [] -> Result[Int] {
  Err(error.failure("refused"))
}
let answer = read()?
print $answer
