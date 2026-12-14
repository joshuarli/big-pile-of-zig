let plan = process.command_argv(p"/bin/sh", ["sh", "-c", "sleep 0.2; touch late"], timeout: 40ms)
let h = spawn plan?
time.sleep(400ms)
if let result = process.wait_timeout([h], 1s)? {
  print (result.status.shell_code()?)
}
print (p"late".exists()?)
