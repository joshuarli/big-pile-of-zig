let c = run.capture --text sh -c "printf '\\377' >&2"
print "unreachable ${c.status.ok}"
