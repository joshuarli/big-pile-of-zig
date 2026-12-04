error SourceFailure = Missing(message: Str) : NotFound
var created = 0
var pulls = 0
var closed = 0
stream items() [io, error] -> Stream[Int] {
  defer { closed += 1 }
  pulls += 1
  yield 1
  pulls += 1
  yield 2
}
proc source(fail: Bool) [io, error] -> Result[Stream[Int], SourceFailure] {
  created += 1
  if fail { Err(.Missing(message: "missing")) } else { Ok(items()) }
}
proc copy(value, fail: Bool) [io, error] {
  [value + item for item in source(fail)]
}
let missing = copy(10, true)
match missing {
  Err(problem) => assert problem.message == "missing"
  Ok(_) => assert false
}
assert [created, pulls, closed] == [1, 0, 0]
let values = copy(10, false)?
assert values == [11, 12]
assert [created, pulls, closed] == [2, 2, 1]
proc first(value) [io, error] {
  for item in source(false) {
    break
  }
  value
}
assert first(7)? == 7
assert [created, pulls, closed] == [3, 3, 2]
print "stream result ownership preserved"
