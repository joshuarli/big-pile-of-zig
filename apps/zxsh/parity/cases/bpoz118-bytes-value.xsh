let db = sqlite.memory()?
let result = db.query("SELECT X'00ff'")?
let value = result.rows[0][0]
if value != null and value is Bytes {
  assert value == b"\x00\xff"
  print "bytes preserved"
}
