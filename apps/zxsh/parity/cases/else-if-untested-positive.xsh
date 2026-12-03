pure shout(name: Str?, other: Str?) -> Str {
  if other == null {
    "none"
  } else if name == null {
    other.upper()
  } else {
    name.upper() + other
  }
}

print shout(null, "ok") ${shout("a", "b")}
