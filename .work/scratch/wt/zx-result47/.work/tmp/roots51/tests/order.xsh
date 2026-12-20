test order { |ctx|
  let source = "use shared.answer as answer\nprint answer.origin()\n"
  let script = test.temp_file(ctx, name: "top.xsh", contents: bytes.from_text(source))?
  let exe = env.get("CHILD")?
  let plain = run.capture --text $exe $script
  assert plain.stdout == "inherited\n", plain.stderr
  let normal = test.run_script(ctx, source)?
  assert normal.stdout == "inherited\n", normal.stderr
  let replaced = test.run_script(ctx, source, env: {XSH_MODULE_PATH: env.get("ONLY")?})?
  assert replaced.stdout == "lib\n", replaced.stderr
  let again = test.run_script(ctx, source)?
  assert again.stdout == "inherited\n", again.stderr
  assert env.get("XSH_MODULE_PATH")? == env.get("COMBINED")?
}
