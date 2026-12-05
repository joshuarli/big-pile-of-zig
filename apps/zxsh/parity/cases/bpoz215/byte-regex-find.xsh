let spans = regex.find_bytes("a\\+", b"\xffaa aa")?
assert spans == [{start: 1, end: 3}, {start: 4, end: 6}]
assert regex.find_bytes("a+", b"AA", extended: true, ignore_case: true)? == [{start: 0, end: 2}]
assert regex.find_bytes("a*", b"b")? == [{start: 0, end: 0}, {start: 1, end: 1}]
assert regex.find_bytes("a", b"a\0") is Err(_)
assert regex.find_bytes("\0", b"a") is Err(_)
