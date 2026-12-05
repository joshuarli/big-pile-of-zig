defer { print "cleanup" }
let rows = run.stream --text sh -c "trap 'echo forwarded >&2; exit 7' TERM; echo first; sleep 0.1; kill -TERM \$PPID; sleep 0.5 & wait"
for row in rows { print $row }
print "unreachable"
