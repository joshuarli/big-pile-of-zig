let db = sqlite.memory()?
defer db.close()
for sql in ["SELECT missing FROM absent", "SELECT FROM", "SELECT bad", "SELECT nofun()"] {
  if let Err(e) = db.query(sql) { print $e.message }
}
if let Err(e) = sqlite.open(p"dir/../miss", .ReadOnly) { print $e.message }
