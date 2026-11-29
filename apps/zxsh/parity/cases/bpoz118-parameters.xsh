proc named(db: SqliteDb) [fs, error] -> Result[Int] {
  let _ = db.query("SELECT :named", [1])?
  1
}
proc count(db: SqliteDb) [fs, error] -> Result[Int] {
  let _ = db.query("SELECT ?", [])?
  1
}
with db = sqlite.memory()? {
  print f"{named(db) ?? -1}"
  print f"{count(db) ?? -2}"
  let result = db.query("SELECT ?2, ?1", [11, 22])?
  if result.rows[0][0] == 22 and result.rows[0][1] == 11 {
    print "positional"
  }
}
