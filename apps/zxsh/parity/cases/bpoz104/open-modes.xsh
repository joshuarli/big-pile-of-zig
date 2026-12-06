let created = sqlite.open(p"state.sqlite")?
let _ = created.execute("CREATE TABLE item (value INTEGER)")?
let _ = created.execute("INSERT INTO item VALUES (1)")?
created.close()
let writer = sqlite.open(p"state.sqlite", mode: .ReadWrite)?
let added = writer.execute("INSERT INTO item VALUES (2)")?
print f"{added} added"
writer.close()
let reader = sqlite.open(p"state.sqlite", mode: .ReadOnly, busy_timeout: 10ms)?
let refused = reader.execute("INSERT INTO item VALUES (3)")
if let Err(e) = refused { print $e.message }
let rows = reader.query("SELECT count(*) FROM item")?
print f"{rows.rows.len()} row"
reader.close()
let missing = sqlite.open(p"missing.sqlite", .ReadWrite)
if let Err(e) = missing { print $e.message }
let _ = sqlite.open(p"absent.sqlite", mode: .ReadOnly)?
