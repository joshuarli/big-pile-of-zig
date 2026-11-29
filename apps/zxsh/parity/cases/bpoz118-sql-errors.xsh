with db = sqlite.memory()? {
  let _ = db.execute("CREATE TABLE item (v)")?
  let produces = db.execute("INSERT INTO item VALUES (1) RETURNING v") ?? -1
  let rows = db.query("SELECT v FROM item")?
  print f"{produces} {rows.rows.len()}"
  let bad = db.execute("INSERT INTO missing VALUES (1)") ?? -2
  print f"{bad}"
}
