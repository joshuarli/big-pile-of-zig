proc f() -> Int {
  let cmd = process.command_argv(p"/bin/echo", ["echo"], env: {VALUE: "\0"})
  let r = process.run(cmd)
  let status = r?
  print (status.exit_code()?)
  return 1
}
print (f())
