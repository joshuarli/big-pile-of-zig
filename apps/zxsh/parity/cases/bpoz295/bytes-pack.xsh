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
showb(bytes.pack_le(4660, 2))
showb(bytes.pack_be(16909060, 4))
showb(bytes.pack_le(255, 1))
showb(bytes.pack_le(256, 1))
showb(bytes.pack_be(65535, 2))
showb(bytes.pack_be(65536, 2))
showb(bytes.pack_le(4294967295, 4))
showb(bytes.pack_le(4294967296, 4))
showb(bytes.pack_le(9223372036854775807, 8))
showb(bytes.pack_be(0, 8))
showb(bytes.pack_le(-1, 8))
showb(bytes.pack_be(-1, 1))
showb(bytes.pack_le(1, 3))
showb(bytes.pack_be(1, 0))
showb(bytes.pack_le(1, -2))
showb(bytes.pack_be(1, 16))
showb(bytes.pack_le(-5, 3))
showb(bytes.pack_le(value: 7, width: 2))
test.error_kind(bytes.pack_be(1, 9), "bytes-pack")
test.error_kind(bytes.pack_le(-1, 2), "bytes-pack")
