proc f() -> Int {
  let r = bytes.unpack_be(b"", 1)
  let _ = r?
  return 1
}
print (f())
