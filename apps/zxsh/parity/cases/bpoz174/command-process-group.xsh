proc describe(shared: Bool) [process, io, error] {
  let shell = "child=$(ps -o pgid= -p $$); parent=$(ps -o pgid= -p $PPID); if test \"$child\" = \"$parent\"; then echo shared; else echo own; fi"
  let plan = process.command_argv(p"/bin/sh", ["sh", "-c", shell], same_group: shared)
  let handle = spawn plan?
  if let finished = process.wait_timeout([handle], 2s)? {
    print (finished.status.shell_code()?)
  }
}
describe(false)
describe(true)
let full = process.command_argv(p"/bin/sh", ["sh", "-c", "exit 4"], p".", {}, b"", p"out", p"err", false, false, 2s, same_group: true)
print (process.run(full)?.shell_code()?)
