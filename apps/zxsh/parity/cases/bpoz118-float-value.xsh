let db = sqlite.memory()?
let result = db.query("SELECT 1.25")?
let value = result.rows[0][0]
if value != null and value is Float {
  let other = db.query("SELECT ? = 1.25", [value])?
  if other.rows[0][0] == 1 { print "float preserved" }
}
