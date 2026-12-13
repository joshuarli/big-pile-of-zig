test trace_formats { |ctx|
  let source = "print hello\n"
  let summary = test.run_xsht_trace(ctx, source, ["--trace-format", "jsonl"])?
  assert summary.status == 0, summary.stderr
  assert summary.stdout == "hello\n"
  assert "\"type\":\"trace.summary\"" in summary.stderr
  assert "\"event_count\":4" in summary.stderr
  assert "\"name\":\"print\"" in summary.stderr
  let events = test.run_xsht_trace(ctx, source, ["--raw", "--trace-format", "jsonl"])?
  assert events.status == 0, events.stderr
  assert "\"kind\":\"core.call\"" in events.stderr
  assert "\"display\":\"hello\",\"hex\":\"68656c6c6f\"" in events.stderr
  let file = test.temp_path(ctx, name: "trace.txt")
  let redirected = test.run_xsht_trace(ctx, source, ["--trace-file", f"{file}"])?
  assert redirected.status == 0, redirected.stderr
  assert redirected.stderr == ""
  assert "trace summary" in file.read_text()?
}
