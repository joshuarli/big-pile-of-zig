proc has_child(target: Path) [fs, error] -> Bool {
  if let Ok(children) = fs.children(target, stat: false, ordered: false) {
    for _ in children { return true }
  }
  false
}
p"items".mkdir()
print (has_child(p"items"))
p"items/a".write("x")
print (has_child(p"items"))
print (has_child(p"missing"))
