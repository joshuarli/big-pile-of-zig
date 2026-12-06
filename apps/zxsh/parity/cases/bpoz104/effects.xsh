proc query(db: SqliteDb) [error] { let _ = db.query("SELECT 1") }
proc transaction(db: SqliteDb) [error] -> Bool { db.in_transaction()? }
proc memory() [error] { let _ = sqlite.memory() }
proc open() [error] { let _ = sqlite.open(p"x.sqlite", mode: .Create) }
