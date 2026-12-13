print "before"
let command = process.command_argv(p"/bin/sh", ["ignored", "-c", "printf 'child:%s\\n' \"$0\"; exit 23"])
unix.exec(command)?
print "unreachable"
