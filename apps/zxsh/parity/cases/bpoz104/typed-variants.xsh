with db = sqlite.memory()? {
  let _ = db.execute("CREATE TABLE item (value INTEGER UNIQUE)")?
  let _ = db.execute("INSERT INTO item VALUES (1)")?
  let dup = db.execute("INSERT INTO item VALUES (1)")
  print (dup is Err(.Constraint {..}))
  print (dup is Err(.Busy {..}))
  match dup {
    Ok(n) => print "ok $n"
    Err(e) => print "err $e.message"
  }
  print (db.query("SELECT ?", []) is Err(.InvalidArgument {..}))
  print (db.execute("SELECT 1") is Err(.InvalidArgument {..}))
  print (db.query("SELECT zeroblob(16777217)") is Err(.Limit {..}))
  print (db.execute("NOT SQL") is Err(.Engine {..}))
  let alias = db
  db.close()
  print (alias.query("SELECT 1") is Err(.Closed {..}))
}
