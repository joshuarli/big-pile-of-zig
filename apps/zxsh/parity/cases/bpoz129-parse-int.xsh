assert " 42 ".parse_int()? == 42
assert "0x10".parse_int()? == 16
assert "1_000".parse_int()? == 1000
