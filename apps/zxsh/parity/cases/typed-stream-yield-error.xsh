error RowsError = Read(message: Str)
proc source() [] -> Result[List[Int], RowsError] {
  return Err(RowsError.Read(message: "source failed"))
}
stream numbers() [io, error] -> Stream[Int] {
  defer { print "closed" }
  yield @source()?
  yield 3
}
proc main() [io, error] {
  for row in numbers() { print f"unexpected {row}" }
}
