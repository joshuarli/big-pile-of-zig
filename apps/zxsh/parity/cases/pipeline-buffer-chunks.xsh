pure chunks(marker, input, size: Int) { let _ = marker; input |> bytes.chunks(size) }
assert chunks(true, b"abcde", 2) == [b"ab", b"cd", b"e"]
assert chunks(7, b"", 3) == []
assert (b"abc" |> bytes.chunks(size: 4)) == [b"abc"]
