with db = sqlite.memory()? {
  let _ = db.execute("CREATE TABLE item(v UNIQUE)")?
  let _ = db.execute("INSERT INTO item VALUES(1)")?
  let _ = db.execute("INSERT INTO item VALUES(1)")?
}
