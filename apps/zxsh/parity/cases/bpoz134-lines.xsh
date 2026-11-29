assert "".lines() == []
assert "a\r\nb\n\n".lines() == ["a", "b", ""]
assert "a\rb".lines() == ["a\rb"]
assert b"".lines() == []
assert b"a\r\nb\n\n".lines() == [b"a", b"b", b""]
assert b"a\rb".lines() == [b"a\rb"]
assert b"a\nb\n".count_lines() == 2
assert b" abc ".trim() == b"abc"
assert b"abc".starts_with(b"ab")
assert b"abc".len() == 3
assert b"abc".byte_at(1) == 98
assert b" \xff ".trim() == b"\xff"
assert b"\xc2\xa0x\xc2\xa0".trim() == b"x"
assert b"\x0bx\x0b".trim() == b"\x0bx\x0b"
assert b"\xff\n".lines() == [b"\xff"]
assert b"a\r".lines() == [b"a"]
assert "a\r".lines() == ["a\r"]
