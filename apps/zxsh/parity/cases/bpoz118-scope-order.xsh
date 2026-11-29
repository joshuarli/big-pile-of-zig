proc close_status(db: SqliteDb) [fs, error] -> Result[Int] {
  db.close()?
  1
}
let outer = sqlite.memory()?
let inner = sqlite.memory()?
with a = outer {
  with b = inner {
    print "inside"
  }
  print f"{close_status(inner) ?? 9}"
  print f"{close_status(outer) ?? 9}"
}
