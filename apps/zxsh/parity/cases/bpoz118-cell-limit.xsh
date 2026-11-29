proc too_many(db: SqliteDb) [fs, error] -> Result[Int] {
  let _ = db.query("WITH RECURSIVE n(x) AS (VALUES(1) UNION ALL SELECT x + 1 FROM n WHERE x < 1000001) SELECT x FROM n")?
  1
}
with db = sqlite.memory()? {
  print f"{too_many(db) ?? -1}"
}
