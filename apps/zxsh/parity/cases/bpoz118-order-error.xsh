proc close_status(db: SqliteDb) [fs, error] -> Result[Int] {
  db.close()?
  1
}
proc broken(db: SqliteDb) [fs, error] -> Result[Int] {
  with held = db {
    fail "failure"
  }
}
with outer = sqlite.memory()? {
  let inner = sqlite.memory()?
  print f"{broken(inner) ?? 2}"
  print f"{close_status(inner) ?? 9}"
  print f"{close_status(outer) ?? 9}"
}
