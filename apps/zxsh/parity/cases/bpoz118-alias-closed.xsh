with db = sqlite.memory()? {
  let alias = db
  alias.close()?
  db.close()?
}
