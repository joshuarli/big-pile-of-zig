pure names(flag: Bool) -> Set[Str] {
  return set.from([]) when flag
  set.empty()
}
assert names(false).is_empty()
assert names(true).is_empty()
