proc broken(db: SqliteDb) [fs, error] -> Result[Int] {
  with held = db {
    fail "body failed"
  }
}
let db = sqlite.memory()?
print f"{broken(db) ?? 9}"
db.close()?
