proc f() -> Int {
  let r = process.run(process.command_argv(p"/bin/sleep", ["sleep", "3"], timeout: 100ms))
  let _ = r?
  return 1
}
print (f())
