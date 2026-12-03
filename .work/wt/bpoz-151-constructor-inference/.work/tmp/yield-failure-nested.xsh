
proc close(message: Str) [io] { print $message }
error RowsError = Late(row: Int)
proc source() [error] -> Result[List[Int], RowsError] { return [1, 2] }
proc fail() [] -> Result[Unit, RowsError] { return Err(RowsError.Late(row: 4)) }
stream child() [io, error] -> Stream[Int] {
  defer close("child-close")
  yield 3
  fail()?
}
stream parent(rows: Stream[Int]) [io, error] -> Stream[Int] {
  defer close("parent-close")
  yield @source()?
  yield @rows
  print "unreachable"
}
proc main() [io, error] {
  for row in parent(child()) { print f"row {row}" }
  print "consumer-after"
}
