print "before"
let plan = process.command_argv(p"/bin/sh", ["sh", "-c", "echo inherited; echo warned >&2; pwd"])
print (process.run(plan)?.exit_code()?)
let scoped = process.command_argv("/bin/sh", ["sh", "-c", "echo \"$ZX_PROBE\"; cat"], env: {ZX_PROBE: "set"}, stdin: b"fed\n")
print (process.run(scoped)?.exit_code()?)
print "after"
