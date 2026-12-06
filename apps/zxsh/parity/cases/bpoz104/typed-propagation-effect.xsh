proc count(db: SqliteDb) [fs] -> Result[Int, SqliteError] {
  let n = db.execute("INSERT INTO item VALUES (1)")?
  n + 1
}
