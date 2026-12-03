let values = [10, 20, 30, 40]
assert values[0..] == [10, 20, 30, 40]
assert values[2..] == [30, 40]
assert values[-1..] == [40]
assert values[-99..] == values
assert values[99..] == []
let end = -9223372036854775807 - 1
assert values[end..] == values
let start = 9223372036854775807
assert values[start..] == []
print "ok"
