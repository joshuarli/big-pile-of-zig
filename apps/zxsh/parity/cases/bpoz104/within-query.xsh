let db = sqlite.memory()?
let interrupted = within 50ms {
  db.query("WITH RECURSIVE n(x) AS (VALUES(0) UNION ALL SELECT x + 1 FROM n WHERE x < 1000000000) SELECT sum(x) FROM n")?
}
if let Err(e) = interrupted { print $e.message }
let value = within 50ms {
  db.query("WITH RECURSIVE n(x) AS (VALUES(0) UNION ALL SELECT x + 1 FROM n WHERE x < 1000000000) SELECT sum(x) FROM n")
}
if let Err(e) = value { print $e.message }
let after = db.query("SELECT 7 AS seven")?
print ${after.columns[0]}
let quick = within 5s { db.query("SELECT 1")? }
if let Ok(table) = quick { print f"{table.rows.len()} row" }
