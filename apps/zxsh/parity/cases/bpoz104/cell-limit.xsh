let db = sqlite.memory()?
let fits = db.query("WITH RECURSIVE n(x) AS (VALUES(1) UNION ALL SELECT x + 1 FROM n WHERE x < 500000) SELECT x, x FROM n")?
print f"{fits.rows.len()} rows"
let over = db.query("WITH RECURSIVE n(x) AS (VALUES(1) UNION ALL SELECT x + 1 FROM n WHERE x < 1000001) SELECT x FROM n")
if let Err(e) = over { print $e.message }
let _ = db.query("WITH RECURSIVE n(x) AS (VALUES(1) UNION ALL SELECT x + 1 FROM n WHERE x < 333334) SELECT x, x, x FROM n")?
