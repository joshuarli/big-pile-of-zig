let slow = process.command_argv(p"/bin/sh", ["sh", "-c", "sleep 5"], timeout: 100ms)
let s = process.run(slow)?
print (s.exit_code()?)
