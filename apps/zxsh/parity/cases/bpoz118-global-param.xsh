let db = sqlite.memory()?
let result = db.query("SELECT 'text'")?
let value = result.rows[0][0]
if value != null and value is Str {
  let again = db.query("SELECT ?", [value])?
  print f"{again.rows.len()}"
}
