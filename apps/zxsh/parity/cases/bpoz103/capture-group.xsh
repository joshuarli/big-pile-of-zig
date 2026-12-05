let out = run.bytes sh -c "yes & yes"
print "unreachable ${out.len()}"
