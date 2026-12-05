p"inputs".mkdir()?
p"inputs/file".write("data")?
for child in fs.children(p"inputs", stat: false)? {
  assert child.size == 4
}
