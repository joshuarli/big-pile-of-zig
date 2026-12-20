let db = sqlite.memory()?
let alias = db
db.close()
let closed = alias.query("SELECT 1")
if let Err(e) = closed { print $e.message }
let m = sqlite.memory()?
let long_table = ["a" for i in range(300)].join("")
for sql in ["SELECT missing FROM absent", "SELECT FROM", "SELECT bad", "SELECT nofun()", f"SELECT * FROM {long_table}"] {
  if let Err(e) = m.query(sql) { print $e.message }
}
let _ = m.execute("CREATE TABLE t (v INTEGER UNIQUE)")?
let _ = m.execute("INSERT INTO t VALUES (1)")?
let constraint = m.execute("INSERT INTO t VALUES (1)")
if let Err(e) = constraint { print $e.message }
let limit = m.query("SELECT zeroblob(16777217)")
if let Err(e) = limit { print $e.message }
let returning = m.execute("INSERT INTO t VALUES (2) RETURNING v")
if let Err(e) = returning { print $e.message }
let named = m.query("SELECT :named", [1])
if let Err(e) = named { print $e.message }
let _ = m.execute("INSERT INTO t VALUES (1)")?
