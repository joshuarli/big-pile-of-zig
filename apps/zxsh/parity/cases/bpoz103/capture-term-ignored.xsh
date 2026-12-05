let out = run.bytes sh -c "trap '' TERM; exec yes"
print "unreachable ${out.len()}"
