with db = sqlite.memory()? {
  let alias = db
  alias.close()?
  print "closed"
}
print "released"
