on TERM [io, fs, error] { p"hook-ready".write("ready")?; print "stream-hook"; exit 42 }
defer { print "cleanup" }
let rows = run.stream --text sh -c "trap 'test -e hook-ready || touch relayed-before; exit 7' TERM; exec 2>/dev/null; sleep 0.1; kill -TERM \$PPID; sleep 0.5 & wait"
for row in rows { print $row }
print "unreachable"
