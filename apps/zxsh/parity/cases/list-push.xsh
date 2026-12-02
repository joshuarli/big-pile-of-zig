var captured = [1]
let original = captured
proc mark(value) {
  captured = captured.push(value)
  value
}
assert mark(42)? == 42
assert captured == [1, 42]
assert original == [1]
let empty: List[Int] = []
assert empty.push(3) == [3]
assert original.push(7).push(8) == [1, 7, 8]
assert original.push(item: 9) == [1, 9]
let unsigned: List[UInt] = [1]
let changed: List[UInt] = unsigned.push(2)
let expected: List[UInt] = [1, 2]
assert changed == expected
