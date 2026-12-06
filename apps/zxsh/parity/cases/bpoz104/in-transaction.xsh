let db = sqlite.memory()?
let _ = db.execute("CREATE TABLE parent (id INTEGER PRIMARY KEY)")?
let _ = db.execute("CREATE TABLE child (id INTEGER REFERENCES parent(id) DEFERRABLE INITIALLY DEFERRED)")?
let _ = db.execute("CREATE TABLE item (value INTEGER UNIQUE)")?
print f"{db.in_transaction()?}"
db.begin()
print f"{db.in_transaction()?}"
let _ = db.execute("INSERT INTO item VALUES (1)")?
let duplicate = db.execute("INSERT INTO item VALUES (1)")
if let Err(e) = duplicate { print $e.message }
print f"{db.in_transaction()?}"
let _ = db.execute("INSERT INTO child VALUES (1)")?
let commit = db.commit()
if let Err(e) = commit { print $e.message }
print f"{db.in_transaction()?}"
db.rollback()
print f"{db.in_transaction()?}"
let alias = db
db.close()
let _ = alias.in_transaction()?
