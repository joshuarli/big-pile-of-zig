with db = sqlite.memory()? {
  let empty = db.query("SELECT 1 AS repeated, 2 AS repeated WHERE 0")?
  print f"{empty.columns[0]} {empty.columns[1]} {empty.rows.len()}"
  let values = db.query("SELECT 2 UNION ALL SELECT 1 ORDER BY 1")?
  print f"{values.rows.len()}"
  if values.rows[0][0] == 1 and values.rows[1][0] == 2 { print "ordered" }
}
