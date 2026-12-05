let out = run.text sh -c "kill -9 $$"
print "unreachable ${out}"
