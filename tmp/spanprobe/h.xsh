let slow = process.command_argv(p"/bin/sh", ["sh", "-c", "sleep 5"], timeout: 100ms)
let r = process.run(slow)
let s = r?
print (s.exit_code()?)
