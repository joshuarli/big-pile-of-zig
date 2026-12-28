let result = match [[99], [7, 8]] {
  ([[value, ..tail], [99]] | [[99], [value, ..tail]]) as original => {
    assert original == [[99], [7, 8]]
    value + tail.len()
  }
  else => 0
}
assert result == 8
let first = match [7, 9] { [value, _] | [_, value] => value, else => 0 }
assert first == 7
let second = match [3, 7, 9] { [1, first, second] | [second, first, 9] => 10 * first + second, else => 0 }
assert second == 73
let third = match [4, 9] { [5, value] | [value, 9] => value, else => 0 }
assert third == 4
proc subject() [io] -> List[Int] { print "subject"; [1] }
proc allowed() [io] -> Bool { print "guard"; false }
let guarded = match subject() {
  [value, ..tail] | [value, ..tail] if allowed() => value + tail.len()
  else => 9
}
assert guarded == 9
print "alternative bindings"
