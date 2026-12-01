proc close_status(db: SqliteDb) [fs, error] -> Result[Int] {
  db.close()?
  1
}
with db = sqlite.memory()? {
  for item in [1] {
    defer { print "loop" }
    with held = db {
      defer { print f"{close_status(held) ?? 9}" }
      break
    }
  }
}
