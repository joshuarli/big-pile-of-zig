test trace_options { |ctx|
  let source = r"""print ${args.join(",")}
run true ?
"""
  let traced = test.run_xsht_trace(ctx, source, ["--trace", "--raw"], ["--", "one"])?
  assert traced.status == 0
  assert traced.stdout == "--,one\n"
  assert "kind=script.enter" in traced.stderr
  assert "kind=core.call" in traced.stderr
  assert "kind=run.start" in traced.stderr
  assert "kind=run.end" in traced.stderr
  assert "kind=script.exit" in traced.stderr
}
