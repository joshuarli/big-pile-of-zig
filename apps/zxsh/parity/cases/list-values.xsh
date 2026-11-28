# Adapted from tests/xsh/list-assignment.xsh at the target,
# test_list_element_assignment_and_aliases: zxsh has no element assignment or
# list equality yet, so the aliases are observed through len and get.
proc main() [error, io] {
  var values = [1, 2, 3]
  let alias = values
  values += [4]
  values += values
  print f"{values.len()} {alias.len()} {values.get(3)?} {values.get(7)?} {alias.get(2)?}"
  let joined = alias + [9]
  print f"{joined.len()} {joined.get(3)?} {alias.len()}"
  var words: List[Str] = []
  words += ["a"]
  let snapshot = words
  words += ["b", "c"]
  print f"{words.len()} {snapshot.len()} {words.get(2)?}"
}
