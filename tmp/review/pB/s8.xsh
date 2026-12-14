error SourceFailure = Missing(message: Str) : NotFound
stream items() [io, error] -> Stream[Int] {
  defer { print "close" }
  print "pull"
  yield 1
  yield 0
  yield 2
}
proc source(fail: Bool) [io, error] -> Result[Stream[Int], SourceFailure] {
  defer { print "source cleanup" }
  if fail { return Err(.Missing(message: "none")) }
  Ok(items())
}
proc copy(value, fail: Bool) [io, error] {
  defer { print "copy cleanup" }
  [value / item for item in source(fail)]
}
let b = copy(10, true)
match b {
  Err(problem) => print "err" $problem.message
  Ok(_) => print "ok"
}
let a = copy(10, false)
print "unreached"
