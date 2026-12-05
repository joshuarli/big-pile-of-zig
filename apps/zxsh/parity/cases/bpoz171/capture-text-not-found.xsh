let c = run.capture --text bpoz171-no-such-program
print "unreachable ${c.status.ok}"
