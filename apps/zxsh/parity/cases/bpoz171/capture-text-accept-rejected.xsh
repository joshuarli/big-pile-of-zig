let c = run.capture --text --accept=[1] sh -c "exit 3"
print "unreachable ${c.status.ok}"
