proc stored(n: Int) [fs, error] -> Result[Bool] {
  with db = sqlite.memory()? {
    let _ = db.execute("CREATE TABLE t (v INTEGER)")?
    let _ = db.execute("INSERT INTO t VALUES (?)", [n * 10])?
    return Ok(db.query("SELECT v FROM t")?.rows[0][0] == n * 10)
  }
}
let rows = [1, 2, 3] |> par-map(jobs: 3) { |n| stored(n)? }
assert rows == [true, true, true]
with parent = sqlite.memory()? {
  let seen = [1, 2] |> par-map(jobs: 2) { |n| parent.query("SELECT 1") is Err(.Closed {..}) }
  print f"{seen[0]} {seen[1]}"
  assert parent.query("SELECT 1")?.rows[0][0] == 1
}
let nested = [1, 2] |> par-map(jobs: 2) { |a| [1, 2, 3] |> par-map(jobs: 2) { |b| a * b } }
assert nested == [[1, 2, 3], [2, 4, 6]]
print "done"
