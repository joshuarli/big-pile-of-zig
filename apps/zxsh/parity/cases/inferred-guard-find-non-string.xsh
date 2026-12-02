pure locate(name) -> Str {
  if let found = name { if let at = found.find("b") { f"at {at}" } else { f"no b in {found}" } } else { "none" }
}
print locate(7)
