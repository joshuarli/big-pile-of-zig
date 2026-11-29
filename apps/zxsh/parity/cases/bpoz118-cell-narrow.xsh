with db = sqlite.memory()? {
  let value = db.query("SELECT 'text'")?.rows[0][0]
  if value != null and value is Str {
    print f"{value}"
  }
}
