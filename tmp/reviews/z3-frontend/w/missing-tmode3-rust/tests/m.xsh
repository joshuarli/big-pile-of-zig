test missing_ok_redirect { |ctx|
  let dir = test.temp_dir(ctx)?
  let plan = process.command_argv(p"/does-not-exist", ["x"], dir, {}, b"", fp"{dir}/out", fp"{dir}/err")
  if let Err(f) = process.run(plan) { assert f.message == "x" } else { assert false }
}
test missing_bad_redirect { |ctx|
  let dir = test.temp_dir(ctx)?
  let plan = process.command_argv(p"/does-not-exist", ["x"], dir, {}, b"", p"/does-not-exist/out", fp"{dir}/err")
  if let Err(f) = process.run(plan) { assert f.message == "x" } else { assert false }
}
