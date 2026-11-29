cli main() {
  with db = sqlite.memory()? {
    let result = db.query("SELECT 1.25")?
    for row in result.rows {
      let real = row[0]
      if real != null and real is Float {
        print f"{real}"
      }
    }
  }
}
