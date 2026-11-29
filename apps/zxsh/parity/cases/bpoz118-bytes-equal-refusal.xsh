cli main() {
  with db = sqlite.memory()? {
    let result = db.query("SELECT X'00ff'")?
    for row in result.rows {
      let binary = row[0]
      if binary != null and binary is Bytes {
        assert binary == b"\x00\xff"
        print "bytes preserved"
      }
    }
  }
}
