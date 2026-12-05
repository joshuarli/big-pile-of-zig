let data = b"abcdefg"
assert data.chunks(3) == [b"abc", b"def", b"g"]
assert data.chunks(size: 30) == [data]
assert b"".chunks(3).is_empty()
