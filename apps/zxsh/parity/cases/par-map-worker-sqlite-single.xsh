proc foreign() [fs, error] -> Result[SqliteDb] {
  let handles = [1] |> par-map(jobs: 2) { |_| sqlite.memory()? }
  handles[0]
}
let f = foreign()?
if let Err(e) = f.in_transaction() { print f"in_transaction {e.message}" } else { print "in_transaction ok" }
if let Err(e) = f.begin() { print f"begin {e.message}" } else { print "begin ok" }
if let Err(e) = f.execute("SELECT 1") { print f"execute {e.message}" } else { print "execute ok" }
with held = f {
  print "body"
}
print "unreachable"
