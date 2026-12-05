let s = run.status --accept=[1] sh -c "exit 3"
print "unreachable ${s.ok}"
