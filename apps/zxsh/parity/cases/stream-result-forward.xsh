var closed = 0
stream numbers(start: Int) [] -> Stream[Int] {
  defer { closed += 1 }
  yield start
  yield start + 1
}
proc open_numbers(start: Int) [] -> Result[Stream[Int]] { Ok(numbers(start)) }
proc forward(start: Int) [] -> Result[Stream[Int]] { open_numbers(start) }
let cursor = forward(5)?
print "opened"
assert closed == 0
for item in cursor {
  print $item
}
assert closed == 1
let again = forward(8)?
for item in again {
  print $item
  break
}
assert closed == 2
print "done"
