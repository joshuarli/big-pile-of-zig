let out = run.text sh -c "echo hi; exit 4"
print "unreachable ${out}"
