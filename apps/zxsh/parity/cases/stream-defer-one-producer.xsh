error CleanupError = Child(message: Str) | Parent(message: Str)
proc child_close() [io, error] -> Result[Unit, CleanupError] {
  print "child-close"
  return Err(CleanupError.Child(message: "child cleanup failed"))
}
proc parent_close() [io, error] -> Result[Unit, CleanupError] {
  print "parent-close"
  return Err(CleanupError.Parent(message: "parent cleanup failed"))
}
stream child() [io, error] -> Stream[Int] {
  defer parent_close()?
  defer child_close()?
  yield @[1, 2]
}
stream parent() [io, error] -> Stream[Int] {
  yield @child()
}
proc main() [io, error] {
  for row in parent() { print f"row {row}"; break }
}
