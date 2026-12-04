pure gather(words: List[Str], include_branch: Bool) -> Set[Str] {
  var seen = set.empty()
  let alias = seen
  if include_branch and alias.is_empty() { seen = seen.add("branch") }
  for word in words { seen = seen.add(word) }
  seen
}
let empty = gather([], false)
let populated = gather(["one", "two", "one"], true)
assert empty.is_empty()
print ${empty.len()} ${populated.to_list().join(",")}
pure gather_count(words: List[Str], include_branch: Bool) -> Int {
  var seen = set.empty()
  let alias = seen
  let before = alias.len()
  if include_branch and alias.is_empty() { seen = seen.add("branch") }
  for word in words { seen = seen.add(word) }
  before + seen.len()
}
print ${gather_count([], false)} ${gather_count(["one", "two", "one"], true)}
