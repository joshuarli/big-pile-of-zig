let out = run.bytes head -c 16777217 /dev/zero
print "unreachable ${out.len()}"
