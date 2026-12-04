pure read(data: Bytes, width: UInt, offset: UInt) -> Result[Int] { bytes.unpack_be(data, width, offset) }
proc main() [error] {
  assert read(b"a", 1, 0)? == 97
  assert bytes.unpack_be(b"\x01\x02\x03\x04", 4)? == 16909060
  assert bytes.unpack_be(width: 2, offset: 1, data: b"\x00\x12\x34")? == 4660
  assert bytes.unpack_be(b"\xff", 1)? == 255
  assert bytes.unpack_be(b"\xff\xff\xff\xff\xff\xff\xff\xff", 8)? == -1
  let bad_width = bytes.unpack_be(b"", 3)
  test.error_kind(bad_width, "bytes-unpack")
  if let Err(e) = bad_width { assert e.message == "width must be 1, 2, 4, or 8" } else { assert false }
  let short = bytes.unpack_be(b"", 1)
  if let Err(e) = short { assert e.message == "requested integer extends past end of byte data" } else { assert false }
  let negative = bytes.unpack_be(b"a", 3, -1)
  if let Err(e) = negative { assert e.message == "offset cannot be negative" } else { assert false }
  let beyond = bytes.unpack_be(b"abc", 1, 9223372036854775807)
  if let Err(e) = beyond { assert e.message == "requested integer extends past end of byte data" } else { assert false }
}
