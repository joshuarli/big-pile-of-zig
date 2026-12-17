let count: UInt = 9000000000
let plan = process.command_argv(p"/bin/sh", ["sh", "-c", "printf '%s|%s|%s|%s|%s|%s\\n' \"$A\" \"$B\" \"$C\" \"$D\" \"$E\" \"$F\""], env: {A: 8080, B: true, C: 250ms, D: p"some/path", E: -4, F: count})
let status = process.run(plan)?
assert status.exited_with(0)
print "ok"
