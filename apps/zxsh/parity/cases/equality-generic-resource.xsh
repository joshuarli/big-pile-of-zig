pure same(a, b) -> Bool { a == b }
proc main() [fs, error] { let db = sqlite.memory()?; print ${same(db, db)} }
