p"nested".mkdir()?
cd (p"nested") {
  with db = sqlite.open(p"relative.sqlite")? {
    let _ = db.execute("CREATE TABLE item (value INTEGER)")?
  }
}
print f"{p"nested/relative.sqlite".exists()?}"
print f"{p"relative.sqlite".exists()?}"
with db = sqlite.open(p"nested/relative.sqlite", mode: .ReadWrite)? {
  let rows = db.query("SELECT value FROM item")?
  print f"{rows.rows.len()} rows"
}
