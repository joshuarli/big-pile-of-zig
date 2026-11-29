proc no_rows(db: SqliteDb) [fs, error] -> Result[Int] {
  let _ = db.query("CREATE TABLE must_not_exist (value)")?
  1
}
with db = sqlite.memory()? {
  print f"{no_rows(db) ?? -1}"
  let _ = db.execute("CREATE TABLE must_not_exist (value)")?
  print "not executed"
}
