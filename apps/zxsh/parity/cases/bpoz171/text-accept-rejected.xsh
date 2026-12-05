let out = run.text --accept=[3] sh -c "printf x; exit 4"
print "unreachable ${out}"
