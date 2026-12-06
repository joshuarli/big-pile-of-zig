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
show(bytes.repeat_prefix_count(b"ababax", b"ab"))
show(bytes.repeat_prefix_count(b"xyxy", b"xy"))
show(bytes.repeat_prefix_count(b"", b"x"))
show(bytes.repeat_prefix_count(b"yxx", b"x"))
show(bytes.repeat_prefix_count(b"aaaa", b"aaa"))
show(bytes.repeat_prefix_count(b"abc", b""))
show(bytes.repeat_prefix_count(data: b"zzz", pattern: b"z"))
test.error_kind(bytes.repeat_prefix_count(b"abc", b""), "bytes-repeat-prefix-count")
