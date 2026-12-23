let minimum = -9223372036854775807 - 1
let maximum = 9223372036854775807
let values = [10, 20, 30, 40]
assert values[1..3] == [20, 30]
assert values[..2] == [10, 20]
assert values[..] == values
assert values[-3..-1] == [20, 30]
assert values[-99..99] == values
assert values[3..1] == []
assert values[..-99] == []
assert values[minimum..maximum] == values
assert values[maximum..minimum] == []
let text = "aé🦀éz"
assert text[1..3] == "é🦀"
assert text[-3..-1] == "é"
assert text[..] == text
assert text[3..1] == ""
assert text[..-99] == ""
assert text[minimum..maximum] == text
assert text[maximum..minimum] == ""
assert text[1..5][1..-1] == "🦀e"
let long = "a line of plain text longer than one block, then é漢🦎 and é漢🦎 again, and plain text after it"
assert long[49..52] == "é漢🦎"
assert long[50..99999] == long[50..]
assert long[-40..-28] == long[long.count_chars() - 40..long.count_chars() - 28]
assert long[..-42] == long[..49]
assert long[-42..52] == "é漢🦎"
let data = b"a\0\xffbcd"
assert data[1..3] == b"\0\xff"
assert data[..2] == b"a\0"
assert data[-3..-1] == b"bc"
assert data[1..5][1..-1] == b"\xffb"
assert data[4..1] == b""
assert data[..-99] == b""
assert data[minimum..maximum] == data
assert data[maximum..minimum] == b""
print "ok"
