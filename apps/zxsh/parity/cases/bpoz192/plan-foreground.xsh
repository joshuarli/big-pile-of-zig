defer { print "cleanup" }
let plan = process.command_argv("sh", ["sh", "-c", r"trap 'echo foreground-forwarded; exit 7' INT; kill -INT $PPID; sleep 0.5 & wait"], same_group: true)
let outcome = process.run(plan)?
print "unreachable"
