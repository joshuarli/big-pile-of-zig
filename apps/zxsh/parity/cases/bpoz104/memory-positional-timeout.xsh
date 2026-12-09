let db = sqlite.memory(5ms)?
let rows = db.query("SELECT 1 AS one")?
print ${rows.columns[0]}
