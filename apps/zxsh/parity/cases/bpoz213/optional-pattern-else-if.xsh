pure choose(target: Path?, flag: Bool) -> Str {
  let selected: Path? = if let found = target { found } else if flag { null } else { null }
  if let chosen = selected { chosen.display() } else { "none" }
}
assert choose(p"present", true) == "present"
assert choose(null, true) == "none"
assert choose(null, false) == "none"
print "ok"
