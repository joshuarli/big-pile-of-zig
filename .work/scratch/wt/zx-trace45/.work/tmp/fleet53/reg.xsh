pure bump(a, b) { var x = a; x += b; x *= b; x -= b; x /= b; x }
pure append(a, b) { var x = a; x += b; x }
pure scale(a, b) { var x = a; x *= b; x /= b; x }
assert bump(10, 2) == 11
assert bump(1.5, 2.0) == 2.5
assert append("a", "b") == "ab"
let input = [1]
assert append(input, [2]) == [1, 2]
assert input == [1]
assert scale(2s, 2) == 2s

