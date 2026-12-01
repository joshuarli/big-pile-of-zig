proc close_status(db: SqliteDb) [fs, error] -> Result[Int] {
  db.close()?
  1
}
proc early(db: SqliteDb) [fs, io, error] -> Result[Int] {
  with held = db {
    defer { print f"{close_status(held) ?? 9}" }
    return 2
  }
}
with db = sqlite.memory()? {
  print f"{early(db)?}"
}
