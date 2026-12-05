let slow = process.command_argv(p"/bin/sh", ["sh", "-c", "sleep 5"], timeout: 100ms)
print (process.run(slow)?.exit_code()?)
