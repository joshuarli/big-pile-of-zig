on TERM [io, fs, error] { p"hook-ready".write("ready")?; print "stream-hook"; exit 42 }
defer { print "cleanup" }
let rows = run.stream --text sh -c "trap 'if test -e hook-ready; then touch relayed-after; else touch relayed-before; fi; exit 7' TERM; sleep 0.1; kill -TERM \$PPID; sleep 0.5 & wait"
for row in rows { print $row }
print "unreachable"
