test scoped { |ctx|
  let source = "let roots = env.get(\"XSH_MODULE_PATH\")?\nprint $roots\n"
  let exe = env.get("CHILD")?
  let script = test.temp_file(ctx, name: "child.xsh", contents: bytes.from_text(source))?
  env ({XSH_MODULE_PATH: "/override"}) {
    let direct = run.capture --text $exe $script
    assert direct.stdout == "/override\n", direct.stdout
    let normal = test.run_script(ctx, source)?
    assert normal.stdout == env.get("COMBINED")? + "\n", normal.stdout
  }
  let final = run.capture --text $exe $script
  assert final.stdout == env.get("COMBINED")? + "\n", final.stdout
}
