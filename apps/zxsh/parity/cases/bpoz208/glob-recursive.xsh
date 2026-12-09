p"tree".mkdir()
cd (p"tree") {
  p"nest".mkdir()
  p".hidden".mkdir()
  p"nest/b.txt".write("")
  p".hidden/c.txt".write("")
  p"a.txt".write("")
  run ln -s nest shortcut
  assert g"**//**/[c-a].txt" == [p".hidden/c.txt", p"a.txt", p"nest/b.txt"]
  assert g"**" == [p".", p".hidden", p"nest"]
  assert g"./nest/?.txt" == [p"./nest/b.txt"]
  assert g"short*/?.txt" == []
  assert g"shortcut/?.txt" == [p"shortcut/b.txt"]
  cd (p"nest") { assert g"*.txt" == [p"b.txt"] }
  assert g"/dev/null" == [p"/dev/null"]
}
