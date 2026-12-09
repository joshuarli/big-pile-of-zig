proc names(dir: Path) [fs] -> Int {
  var count = 0
  for entry in fs.children(dir) {
    count += 1
  }
  count
}
print (names(p"/"))
