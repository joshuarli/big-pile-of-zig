defer { print "cleanup" }
let plan = process.command_argv("sh", ["sh", "-c", r"trap 'echo handle-forwarded; exit 7' INT; touch ready; sleep 0.5 & wait"])
let child = spawn plan?
while !p"ready".exists() { time.sleep(5ms) }
process.kill(process.current_pid()?, "INT")?
print "unreachable"
