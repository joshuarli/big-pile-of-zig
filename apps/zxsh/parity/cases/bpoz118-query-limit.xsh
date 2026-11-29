proc too_large(db: SqliteDb) [fs, error] -> Result[Int] {
  let _ = db.query("SELECT zeroblob(16777217)")?
  1
}
with db = sqlite.memory()? {
  print f"{too_large(db) ?? -1}"
}
