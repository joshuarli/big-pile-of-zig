test sqlite_trace { |ctx|
  let source = """
let db = sqlite.memory()?
let _ = db.query("SELECT ?", ["sqlite-secret-972"])?
db.close()?
"""
  let events = test.run_xsht_trace(ctx, source, ["--raw", "--trace-format", "jsonl"])?
  assert events.status == 0, events.stderr
  assert "\"api_id\":\"module.sqlite.memory\"" in events.stderr
  assert "\"api_id\":\"method.SqliteDb.query\"" in events.stderr
  assert "\"api_id\":\"method.SqliteDb.close\"" in events.stderr
  assert "sqlite-secret-972" not in events.stderr
}
