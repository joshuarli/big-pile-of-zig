proc show(r: Result[Int]) {
  match r {
    Ok(v) => print f"ok {v}"
    Err(e) => print f"err {e.message}"
  }
}
proc showb(r: Result[Bytes]) {
  match r {
    Ok(v) => {
      var parts: List[Str] = []
      var i = 0
      while i < v.len() {
        parts += [f"{v.byte_at(i) ?? -1}"]
        i += 1
      }
      print f"ok {parts.join(" ")}"
    }
    Err(e) => print f"err {e.message}"
  }
}
show(bytes.unpack_le(b"4\x12", 2))
show(bytes.unpack_be(b"\x01\x02\x03\x04", 4))
show(bytes.unpack_le(b"xx\x01\x02", 2, 2))
show(bytes.unpack_be(b"xx\x01\x02", 2, offset: 2))
show(bytes.unpack_le(b"\xff\xff\xff\xff\xff\xff\xff\xff", 8))
show(bytes.unpack_be(b"\x80\0\0\0\0\0\0\0", 8))
show(bytes.unpack_le(b"\x01", 2))
show(bytes.unpack_le(b"\x01\x02", 2, 1))
show(bytes.unpack_le(b"\x01\x02", 2, 3))
show(bytes.unpack_be(b"\x01\x02\x03", 3))
show(bytes.unpack_le(b"", 0))
show(bytes.unpack_le(b"\x01", 1, -1))
show(bytes.unpack_be(b"\x01", 9, -1))
show(bytes.unpack_le(b"\x01", 9, 5))
show(bytes.unpack_le(b"\x01", 1, 9223372036854775807))
show(bytes.unpack_be(data: b"\x00\x2a", width: 2))
test.error_kind(bytes.unpack_le(b"", 2), "bytes-unpack")
test.error_kind(bytes.unpack_be(b"\x01", 1, -1), "bytes-unpack")
test.error_kind(bytes.unpack_be(b"\x01", 5), "bytes-unpack")
