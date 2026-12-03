let minimum = -9223372036854775807 - 1
let maximum = 9223372036854775807
let text = "aé🙂z"
assert text[1..] == "é🙂z"
assert text[-2..] == "🙂z"
assert text[-99..] == text
assert text[99..] == ""
assert text[minimum..] == text
assert text[maximum..] == ""
let raw = b"a\xff\x00z"
assert raw[1..] == b"\xff\x00z"
assert raw[-2..] == b"\x00z"
assert raw[-99..] == raw
assert raw[99..] == b""
assert raw[minimum..] == raw
assert raw[maximum..] == b""
print "ok"
