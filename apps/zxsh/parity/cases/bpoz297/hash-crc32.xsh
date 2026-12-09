for data in [b"", b"a", b"abc", b"123456789", b"\xff\xff\xff\xff", b"The quick brown fox jumps over the lazy dog"] {
  print f"{hash.crc32(data)} {hash.crc32c(data)}"
}
print hash.crc32(data: b"x")
