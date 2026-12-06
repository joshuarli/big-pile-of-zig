on TERM [io, fs, error] { p"hook-ready".write("ready")?; print "hook"; exit 42 }
defer { print "cleanup" }
var data = "input"
for i in range(18) { data += data }
let command = r"trap 'if test -e hook-ready; then touch relayed-after; else touch relayed-before; fi; exit 7' TERM; kill -TERM $PPID; sleep 1 & wait"
let plan = process.command_argv("sh", ["sh", "-c", command], p".", {}, bytes.from_text(data))
let child = spawn plan?
while true {}
