let out = run.bytes sh -c "kill -TERM \$\$"
print "unreachable ${out.len()}"
