pure shout(name: Str?, other: Str?) -> Str {
  if other == null {
    "none"
  } else if name == null {
    other.upper()
  } else {
    name.upper() + other
  }
}

pure broken(name: Str?, loud: Bool) -> Str {
  if loud {
    "loud"
  } else {
    name.upper()
  }
}

print shout("a", "b") broken("a", false)
