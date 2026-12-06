proc foreign() [fs, error] -> Result[SqliteDb] {
  let handles = [1, 2] |> par-map(jobs: 2) { |_| sqlite.memory()? }
  handles[0]
}
proc body_fails(db: SqliteDb) [fs, error] {
  with held = db {
    fail "body failed first"
  }
}
body_fails(foreign()?)
