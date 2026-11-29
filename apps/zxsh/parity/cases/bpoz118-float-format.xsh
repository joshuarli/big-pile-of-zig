cli main() {
  with db = sqlite.memory()? {
    let result = db.query("SELECT 1.0 UNION ALL SELECT 100000000000000000000.0 UNION ALL SELECT -0.0 UNION ALL SELECT 0.0000001")?
    for row in result.rows {
      let value = row[0]
      if value != null and value is Float { print f"{value}" }
    }
  }
}
