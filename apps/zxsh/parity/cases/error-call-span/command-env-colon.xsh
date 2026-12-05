proc f() -> Int {
  let cmd = process.command_argv(p"/bin/echo", ["echo"], env: {PATH: [p"a:b"]})
  let _ = process.run(cmd)?
  return 1
}
print (f())
