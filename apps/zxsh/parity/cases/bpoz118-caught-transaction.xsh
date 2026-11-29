with db = sqlite.memory()? {
  let create = db.execute("CREATE TABLE item (value INTEGER UNIQUE)")?
  print f"{create}"
  db.begin()?
  let first = db.execute("INSERT INTO item VALUES (1)")?
  let duplicate = db.execute("INSERT INTO item VALUES (1)") ?? -1
  let second = db.execute("INSERT INTO item VALUES (2)")?
  db.commit()?
  print f"{first}, {duplicate}, {second}"
  let rows = db.query("SELECT value FROM item ORDER BY value")?.rows
  print f"{rows.len()}"
}
