assert bytes.from_text("é") == b"\xc3\xa9"
assert bytes.from_text("") == b""
