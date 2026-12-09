let plan = process.command_argv("true", ["true"])
match process.run(plan) {
  Ok(status) => print (status.code)
  Err(e) => print (e.message)
}
