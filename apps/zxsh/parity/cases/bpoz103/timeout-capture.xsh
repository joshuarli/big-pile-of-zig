let out = run.bytes --timeout=200ms sh -c "trap 'echo term > marker' TERM; printf partial; sleep 30 & wait"
print "unreachable ${out.len()}"
