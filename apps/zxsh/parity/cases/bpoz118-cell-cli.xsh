cli main() {
  with db = sqlite.memory()? {
    let result = db.query("SELECT 'text'")?
    for row in result.rows {
      let value = row[0]
      if value != null and value is Str {
        print f"{value}"
      }
    }
  }
}
