proc foreign() [fs, error] -> Result[SqliteDb] {
  let dbs = [1, 2] |> par-map(jobs: 2) { |_| sqlite.memory()? }
  dbs[0]
}
let f = foreign()?
assert f.query("SELECT 1") is Err(.Closed {..})
if let Err(e) = f.close() { print $e.message }
with local = sqlite.memory()? {
  assert local.query("SELECT 1")?.rows[0][0] == 1
}
print "ok"
with parent = sqlite.memory()? {
  let seen = [1, 2] |> par-map(jobs: 2) { |n| parent.query("SELECT 1") is Err(.Closed {..}) }
  print f"{seen[0]} {seen[1]}"
  assert parent.query("SELECT 1")?.rows[0][0] == 1
}
