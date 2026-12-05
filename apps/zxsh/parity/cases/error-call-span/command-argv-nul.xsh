proc f(item: Str) -> Int {
  let _ = process.command_argv(p"/bin/echo", ["echo", item])
  return 1
}
print (f("\0"))
