on TERM [io, fs, error] { p"hook-ready".write("ready")?; print "hook"; exit 42 }
defer { print "cleanup" }
let plan = process.command_argv("sh", ["sh", "-c", r"trap 'if test -e hook-ready; then echo plan-after-hook; else echo plan-before-hook; fi; exit 0' TERM; kill -TERM $PPID; sleep 0.5 & wait"])
let outcome = process.run(plan)?
print "unreachable"
