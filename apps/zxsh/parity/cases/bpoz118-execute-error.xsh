with db = sqlite.memory()? {
  let _ = db.execute("INSERT INTO missing VALUES (1)")?
}
