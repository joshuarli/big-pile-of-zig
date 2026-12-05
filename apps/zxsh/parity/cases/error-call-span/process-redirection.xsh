proc f() -> Int {
  let r = process.run(process.command_argv(p"/bin/cat", ["cat"], stdin: p"span-fixture-not-present"))
  let _ = r?
  return 1
}
print (f())
