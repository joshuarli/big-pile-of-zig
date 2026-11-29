proc f(db: SqliteDb, flag: Bool) [fs, error] -> Result[Int] {
  with held = db {
    if flag { return 1 } else { return 2 }
  }
}
let db = sqlite.memory()?
print f"{f(db, true)?}"
