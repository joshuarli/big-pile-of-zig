test context_paths { |ctx|
  assert ctx.file.name() == "path-test-context.xsh"
  assert ctx.temp_root.exists()?
  fp"{ctx.temp_root}/note".write("ok")
  assert fp"{ctx.temp_root}/note".read_text()? == "ok"
}
