let plan = process.command_argv(p"/bin/sh", ["sh", "-c", "sleep 1; exit 17"], timeout: 30ms)
let child = spawn plan?
if let finished = process.wait_timeout([child], 2s)? {
  print (finished.status.shell_code()?)
}
