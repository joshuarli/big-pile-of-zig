let plan = process.command_argv(p"/bin/sh", ["sh", "-c", "exit 17"])
let child = spawn plan?
if let finished = process.wait_timeout([child], 2s)? {
  print (finished.status.shell_code()?)
}
