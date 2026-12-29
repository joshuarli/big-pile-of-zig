proc recovered() -> Result[Int] {
  let note = Err(error.failure("x")) ?? { |problem| problem.message }
  note.byte_len()
}
print ${recovered()?}
