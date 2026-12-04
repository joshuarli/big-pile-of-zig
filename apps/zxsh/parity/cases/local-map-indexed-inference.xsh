proc create() -> Map[Path, Int] {
  var entries = map.empty()
  let previous = entries
  entries[p"first"] = 19
  assert previous.len() == 0
  (entries)
}
assert create().get(p"first")? == 19
