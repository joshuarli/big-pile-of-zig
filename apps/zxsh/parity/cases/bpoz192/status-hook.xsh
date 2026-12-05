on TERM [io] { print "status-hook"; exit 42 }
defer { print "cleanup" }
let status = run.status sh -c "trap 'echo status-forwarded; exit 7' TERM; kill -TERM \$PPID; sleep 0.5 & wait"
print "unreachable"
