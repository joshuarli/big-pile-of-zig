with db = sqlite.memory()? {
  let _ = db.execute("CREATE TABLE item (value INTEGER)")?
  db.begin(mode: .Immediate)?
  let _ = db.execute("INSERT INTO item VALUES (1)")?
  db.rollback()?
  let before = db.query("SELECT value FROM item")?
  print f"{before.rows.len()}"
  db.begin()?
  let _ = db.execute("INSERT INTO item VALUES (2)")?
  db.commit()?
  let after = db.query("SELECT value FROM item")?
  print f"{after.rows.len()}"
}
