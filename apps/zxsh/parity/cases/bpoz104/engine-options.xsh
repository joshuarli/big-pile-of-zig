let db = sqlite.memory()?
let quoted = db.query("SELECT \"text\" AS v")
if let Err(e) = quoted { print $e.message } else { print "double-quoted literal accepted" }
let _ = db.execute("CREATE TABLE quoted (v TEXT DEFAULT \"none\")")?
let like = db.query("SELECT x'616263' LIKE 'abc' AS v")?
print f"{like.rows[0][0] == 1}"
let sound = db.query("SELECT soundex('Robert')")?
print f"{sound.rows[0][0] == "R163"}"
for sql in ["CREATE VIRTUAL TABLE r USING rtree(id, a, b)", "CREATE VIRTUAL TABLE f3 USING fts3(body)", "CREATE VIRTUAL TABLE f4 USING fts4(body)", "CREATE VIRTUAL TABLE f5 USING fts5(body)", "INSERT INTO f5 VALUES ('snow on the ground')", "INSERT INTO f3 VALUES ('rain and snow')", "CREATE TABLE plain (v INTEGER)", "CREATE INDEX plain_v ON plain (v)", "INSERT INTO plain VALUES (1), (2), (2)", "ANALYZE"] {
  let r = db.execute(sql)
  if let Err(e) = r { print f"{sql}: {e.message}" } else { print f"{sql}: ok" }
}
for sql in ["SELECT count(*) FROM f5 WHERE f5 MATCH 'snow'", "SELECT count(*) FROM f3 WHERE f3 MATCH '(rain OR hail) AND snow'", "SELECT count(*) > 0 FROM sqlite_stat4", "SELECT count(*) > 0 FROM dbstat", "SELECT load_extension('nope')"] {
  let r = db.query(sql)
  if let Err(e) = r { print f"{sql}: {e.message}" } else { print f"{sql}: {r?.rows[0][0] == 1}" }
}
