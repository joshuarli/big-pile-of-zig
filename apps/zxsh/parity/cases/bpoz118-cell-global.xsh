let db = sqlite.memory()?
let result = db.query("SELECT 'text'")?
let value = result.rows[0][0]
if value != null and value is Str {
  print f"{value}"
}
