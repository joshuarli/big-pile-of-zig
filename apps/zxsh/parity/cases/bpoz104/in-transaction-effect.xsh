proc probe(db: SqliteDb) [error] -> Bool {
  db.in_transaction()?
}
