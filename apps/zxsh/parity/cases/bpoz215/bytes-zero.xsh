assert bytes.zero(3)? == b"\0\0\0"
assert bytes.zero(length: 0)? == b""
assert bytes.zero(-1) is Err(_)
