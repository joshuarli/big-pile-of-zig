let root = fs.open_root(p".")?
root.mkdir(p"top/inner.d".require(RelPath)?, parents: true)
let listing = root.children(p"top", max_entries: 10)?
for child in listing.children {
  print (child.name())
  print (child.basename())
  continue unless child.name().starts_with("inner")
  print "starts with inner"
}
let rel = p"a/b/c.txt".require(RelPath)?
print (rel.name())
print (rel.basename())
