proc f() -> Int {
  let r = process.run(process.command_argv(p"/span-fixture-not-present", ["missing"]))?.exit_code()
  let _ = r?
  return 1
}
print (f())
