for raw in [b"ordinary", b"-\xff", b"\xff"] {
  if let Ok(value) = raw.utf8() {
    print $value
  } else if raw.starts_with(b"-") {
    print option
  } else if let Ok(other) = b"fallback".utf8() {
    print $other
  } else {
    print unreachable
  }
}
