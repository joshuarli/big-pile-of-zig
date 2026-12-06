proc insert(db: SqliteDb) [fs] -> Result[Int, SqliteError] {
  db.execute("INSERT INTO item VALUES (1)")
}
with db = sqlite.memory()? {
  let _ = db.execute("CREATE TABLE item (value INTEGER UNIQUE)")?
  let _ = insert(db)?
  match insert(db) {
    Ok(_) => print "ok"
    Err(SqliteError.Constraint { message, operation, code, extended_code }) => print "$message|$operation|${code ?? -1}|${extended_code ?? -1}"
    Err(_) => print "other"
  }
  match db.execute("NOT SQL") {
    Ok(_) => print "ok"
    Err(SqliteError.Engine { code, extended_code }) => print "${code ?? -1} ${extended_code ?? -1}"
    Err(_) => print "other"
  }
  match db.query("SELECT ?", []) {
    Ok(_) => print "ok"
    Err(SqliteError.InvalidArgument { code, operation }) => print "code=${code ?? -1} $operation"
    Err(_) => print "other"
  }
  match sqlite.open(p"/nonexistent-dir-x/db", mode: .ReadOnly) {
    Ok(_) => print "ok"
    Err(SqliteError.Open { code, extended_code, operation }) => print "open ${code ?? -1} ${extended_code ?? -1} $operation"
    Err(_) => print "other"
  }
}
