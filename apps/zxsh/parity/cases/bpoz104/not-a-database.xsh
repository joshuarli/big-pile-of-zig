p"junk.sqlite".write("this is not a database file, only some text that is long enough to fill a header block")?
let db = sqlite.open(p"junk.sqlite")?
let read = db.query("SELECT 1 FROM sqlite_master")
if let Err(e) = read { print $e.message }
let _ = db.execute("CREATE TABLE t (v)")?
