cli main() {
  with db = sqlite.memory()? {
    let result = db.query("SELECT 1, 1.25, 'text', X'00ff', NULL")?
    for row in result.rows {
      let integer = row[0]
      let real = row[1]
      let text = row[2]
      let binary = row[3]
      let empty = row[4]
      if integer != null and integer is Int { print f"{integer}" }
      if real != null and real is Float { print "float" }
      if text != null and text is Str { print f"{text}" }
      if binary != null and binary is Bytes { print "bytes" }
      if empty == null { print "null" }
    }
  }
}
