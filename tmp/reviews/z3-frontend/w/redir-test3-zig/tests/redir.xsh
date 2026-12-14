test redirection_failure { |ctx|
  let dir = test.temp_dir(ctx)?
  let plan = process.command_argv(p"/bin/true", ["x"], dir, {}, b"", p"/does-not-exist/out", fp"{dir}/err")
  if let Err(failure) = process.run(plan) { assert failure.message == "No such file or directory (os error 2)" } else { assert false }
}
test redirection_failure_old { |ctx|
  let dir = test.temp_dir(ctx)?
  let plan = process.command_argv(p"/bin/true", ["x"], dir, {}, b"", p"/does-not-exist/out", fp"{dir}/err")
  let status = process.run(plan)?
  if let Err(failure) = status.exit_code() { assert failure.message == "status was not an exit" } else { assert false }
}
