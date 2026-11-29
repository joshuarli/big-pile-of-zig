with db = sqlite.memory()? {
  let foreign_keys = db.query("PRAGMA foreign_keys")?
  let busy_timeout = db.query("PRAGMA busy_timeout")?
  if foreign_keys.rows[0][0] == 1 and busy_timeout.rows[0][0] == 5000 {
    print "defaults enabled"
  }
  let _ = db.execute("CREATE TABLE parent (id INTEGER PRIMARY KEY)")?
  let _ = db.execute("CREATE TABLE child (parent INTEGER REFERENCES parent(id))")?
  print f"{db.execute("INSERT INTO child VALUES (7)") ?? -1}"
}
