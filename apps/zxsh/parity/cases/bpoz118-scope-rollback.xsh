proc early(file: Path) [fs, error] -> Result[Int] {
  with db = sqlite.open(file)? {
    db.begin()?
    let _ = db.execute("INSERT INTO item VALUES (1)")?
    return 1
  }
}
proc broken(file: Path) [fs, error] -> Result[Int] {
  with db = sqlite.open(file)? {
    db.begin()?
    let _ = db.execute("INSERT INTO item VALUES (2)")?
    fail "failure"
  }
}
let file = p"rollback.sqlite"
with db = sqlite.open(file)? {
  let _ = db.execute("CREATE TABLE item (value INTEGER)")?
}
print f"{early(file)?}"
print f"{broken(file) ?? -1}"
with db = sqlite.open(file)? {
  db.begin()?
  let _ = db.execute("INSERT INTO item VALUES (3)")?
}
with db = sqlite.open(file)? {
  let result = db.query("SELECT value FROM item")?
  print f"{result.rows.len()}"
}
