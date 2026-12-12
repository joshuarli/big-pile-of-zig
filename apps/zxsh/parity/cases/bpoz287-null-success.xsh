proc choose(value: Str?) -> Result[Str?] {
  if let found = value { Ok(found) } else { Ok(null) }
}
assert choose(null)? == null
assert choose("yes")? == "yes"
