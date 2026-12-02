stream values(value) {
  defer { print "closed" }
  print "first"
  yield value
  print "second"
  yield value
}
proc direction() -> Bool { print "config"; true }
proc sorted(value) { values(value) |> sort(desc: direction()) }
proc empty_sorted(value) { values(value) |> take(0) |> sort(desc: direction()) }
assert sorted(7)? == [7, 7]
assert empty_sorted("kept")? == []
