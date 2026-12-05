let out = run.bytes sh -c "echo hi; exit 4"
print "unreachable ${out.len()}"
