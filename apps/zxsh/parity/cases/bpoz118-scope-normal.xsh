let db = sqlite.memory()?
with held = db {
  print "body"
}
db.close()?
