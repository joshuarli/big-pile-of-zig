let slow = process.command_argv(p"/bin/sh", ["sh", "-c", "sleep 5"], timeout: 100ms)
let r = process.run(slow)
print (r?.exit_code()?)
