pure label(raw: Bytes, enabled: Bool) -> Str {
  let selected = if let Ok(value) = raw.utf8() { value } else if enabled { "enabled" } else { "disabled" }
  selected
}
print ${label(b"ordinary", false)}
print ${label(b"\xff", true)}
print ${label(b"\xff", false)}
