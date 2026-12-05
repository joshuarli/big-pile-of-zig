proc f(argv: List[Str]) -> Int {
  let plan = process.command_argv(p"/bin/echo", argv)
  let r = process.run(plan)
  let _ = r?
  return 1
}
let argv: List[Str] = []
print (f(argv))
