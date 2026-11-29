proc early(db: SqliteDb) [fs, error] -> Result[Int] {
  with held = db {
    return 1
  }
}
let db = sqlite.memory()?
print f"{early(db)?}"
db.close()?
