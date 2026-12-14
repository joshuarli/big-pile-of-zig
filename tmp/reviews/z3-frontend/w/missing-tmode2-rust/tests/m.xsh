test missing_ok_redirect { |ctx|
  let dir = test.temp_dir(ctx)?
  let plan = process.command_argv(p"/does-not-exist", ["x"], dir, {}, b"", fp"{dir}/out", fp"{dir}/err")
  match process.run(plan) {
    Ok(status) => { match status.exit_code() { Ok(c) => fail "code"; Err(f) => fail f"exitErr {f.message}" } }
    Err(f) => fail f"runErr {f.message}"
  }
}
test missing_bad_redirect { |ctx|
  let dir = test.temp_dir(ctx)?
  let plan = process.command_argv(p"/does-not-exist", ["x"], dir, {}, b"", p"/does-not-exist/out", fp"{dir}/err")
  match process.run(plan) {
    Ok(status) => { match status.exit_code() { Ok(c) => fail "code"; Err(f) => fail f"exitErr {f.message}" } }
    Err(f) => fail f"runErr {f.message}"
  }
}
