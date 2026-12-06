pure compact(data: Bytes, target: Int) -> Result[Bytes] {
  bytes.squeeze(data:, byte: target)
}
let data = compact(b"aa\xff\xffbb\xff\x00\x00", 255)?
assert data == b"aa\xffbb\xff\x00\x00"
assert bytes.squeeze(data, 0)? == b"aa\xffbb\xff\x00"
assert bytes.squeeze(b"", 255)? == b""
print "squeezed"
