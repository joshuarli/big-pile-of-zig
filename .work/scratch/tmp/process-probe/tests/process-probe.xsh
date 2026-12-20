proc execute(ctx: TestContext, vars: Record) [fs, process, error] -> Result[Int] {
  let dir = test.temp_dir(ctx)?
  let out = fp"{dir}/out"
  let err = fp"{dir}/err"
  let plan = process.command_argv(p"/bin/sh", ["chosen", "-c", "printf '%s:%s' \"$0\" \"$FLAG\"; cat; printf err >&2; exit 7"], dir, vars, b"input", out, err)
  let status = process.run(plan)?
  assert out.read_bytes()? == b"chosen:valueinput"
  assert err.read_text()? == "err"
  Ok(status.exit_code()?)
}
test command { |ctx|
  assert execute(ctx, {FLAG: "value"})? == 7
}
test missing { |ctx|
  let dir = test.temp_dir(ctx)?
  let plan = process.command_argv(p"/does-not-exist", ["x"], dir, {}, b"", fp"{dir}/out", fp"{dir}/err")
  let status = process.run(plan)?
  if let Ok(_) = status.exit_code() { assert false }
}
test raw_argv { |ctx|
  let dir = test.temp_dir(ctx)?
  let out = fp"{dir}/out"
  let err = fp"{dir}/err"
  let word = b"x\xff" as Path
  let plan = process.command_argv(p"/bin/sh", [p"ignored", p"-c", p"printf %s \"$1\"", p"zero", word], dir, {}, b"", out, err)
  assert process.run(plan)?.exit_code()? == 0
  assert out.read_bytes()? == b"x\xff"
}
test redirection_failure { |ctx|
  let dir = test.temp_dir(ctx)?
  let plan = process.command_argv(p"/bin/sh", ["sh", "-c", "exit 0"], dir, {}, b"", p"/does-not-exist/out", fp"{dir}/err")
  if let Err(failure) = process.run(plan) { assert failure.message == "No such file or directory (os error 2)" } else { assert false }
}
test shared_output { |ctx|
  let dir = test.temp_dir(ctx)?
  let out = fp"{dir}/out"
  let plan = process.command_argv(p"/bin/sh", ["x", "-c", "printf a; printf b >&2; printf c"], dir, {}, b"", out, out)
  let status = process.run(plan)?
  assert status.exit_code()? == 0
  assert out.read_bytes()? == b"abc"
}
test path_environment { |ctx|
  let dir = test.temp_dir(ctx)?
  let out = fp"{dir}/out"
  let plan = process.command_argv(p"/bin/sh", ["x", "-c", "printf %s \"$FLAG\""], dir, {FLAG: [p"/a", p"/b"]}, b"", out, fp"{dir}/err")
  let status = process.run(plan)?
  assert status.exit_code()? == 0
  assert out.read_bytes()? == b"/a:/b"
}
test missing_cwd { |ctx|
  let dir = test.temp_dir(ctx)?
  let plan = process.command_argv(p"/bin/sh", ["sh", "-c", "exit 0"], p"/does-not-exist", {}, b"", fp"{dir}/out", fp"{dir}/err")
  let status = process.run(plan)?
  if let Err(failure) = status.exit_code() { assert failure.message == "status was not an exit" } else { assert false }
}
test signaled { |ctx|
  let dir = test.temp_dir(ctx)?
  let plan = process.command_argv(p"/bin/sh", ["x", "-c", "kill -TERM $$"], dir, {}, b"", fp"{dir}/out", fp"{dir}/err")
  let status = process.run(plan)?
  if let Ok(_) = status.exit_code() { assert false }
}
