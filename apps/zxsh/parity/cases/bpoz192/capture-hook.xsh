on INT [io, fs, error] { p"hook-ready".write("ready")?; print "capture-hook"; exit 42 }
defer { print "cleanup" }
let text = run.text sh -c "trap 'if test -e hook-ready; then touch relayed-after; else touch relayed-before; fi; exit 7' INT; kill -INT \$PPID; sleep 0.5 & wait"
print "unreachable"
