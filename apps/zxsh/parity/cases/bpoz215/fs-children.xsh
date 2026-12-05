p"inputs".mkdir()?
p"inputs/b".write("data")?
p"inputs/a".mkdir()?
p"inputs/link".symlink(to: p"b")?
var names: List[Str] = []
var kinds: List[Str] = []
for child in fs.children(p"inputs", stat: false, ordered: true)? {
  names += [child.name]
  kinds += [child.kind]
  assert child.path.name() == child.name
}
assert names == ["a", "b", "link"]
assert kinds == ["dir", "file", "symlink"]
assert fs.children(p"missing") is Err(_)
var sizes: List[Int] = []
for child in fs.children(p"inputs")? {
  if child.kind == "file" { sizes += [child.size] }
}
assert sizes == [4]
var live_names: List[Str] = []
for child in fs.children(p"inputs", ordered: false)? {
  live_names += [child.name]
}
assert live_names.len() == 3
assert "a" in live_names and "b" in live_names and "link" in live_names
