proc count(db: SqliteDb) [fs, error] -> Result[Int, SqliteError] {
  let n = db.execute("INSERT INTO item VALUES (1)")?
  n + 1
}
proc broad(db: SqliteDb) [fs, error] -> Result[Int] {
  let n = db.execute("INSERT INTO item VALUES (1)")?
  n
}
with db = sqlite.memory()? {
  let _ = db.execute("CREATE TABLE item (value INTEGER UNIQUE)")?
  print count(db)?
  print (count(db) is Err(.Constraint {..}))
  print (broad(db) is Err(_))
  match count(db) {
    Ok(_) => print "ok"
    Err(SqliteError.Constraint { operation }) => print "constraint $operation"
    Err(_) => print "other"
  }
}
