# A for loop over a fallible stream propagates its failure as `?` does.
proc names(dir: Path) [fs, error] -> Int {
  var count = 0
  for entry in fs.children(dir) {
    count += 1
  }
  count
}

print (names(p"/") > 0)
for entry in fs.children(p"/") {
  print "seen"
  break
}
print (names(p"/nonexistent-bpoz289"))
print "after"
