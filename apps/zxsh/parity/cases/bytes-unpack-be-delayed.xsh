proc main() [error] { let result = bytes.unpack_be(b"", 1); let value = result?; print $value }
