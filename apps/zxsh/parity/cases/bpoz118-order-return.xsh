proc close_status(db: SqliteDb) [fs, error] -> Result[Int] {
  db.close()?
  1
}
proc early(db: SqliteDb) [fs, error] -> Result[Int] {
  with held = db {
    return 2
  }
}
with outer = sqlite.memory()? {
  let inner = sqlite.memory()?
  print f"{early(inner)?}"
  print f"{close_status(inner) ?? 9}"
  print f"{close_status(outer) ?? 9}"
}
