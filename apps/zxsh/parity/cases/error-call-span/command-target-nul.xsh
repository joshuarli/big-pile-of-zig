proc f(target: Str) -> Int {
  let _ = process.command_argv(target, ["echo"])
  return 1
}
print (f("\0"))
