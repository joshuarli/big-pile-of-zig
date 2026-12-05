let s = run.status --accept=[0] sh -c "kill -9 $$"
print "unreachable ${s.ok}"
