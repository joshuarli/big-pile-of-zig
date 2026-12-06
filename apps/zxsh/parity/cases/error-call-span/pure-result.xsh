pure read() -> Result[Int] {
  let value: Result[Int] = Err(error.failure("refused"))
  let answer = value?
  Ok(answer)
}
let answer = read()?
print $answer
