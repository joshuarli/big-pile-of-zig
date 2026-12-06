let plain = try run sh -c "exit 3"
let status = try run.status sh -c "exit 3"
let accepted = try run.status --accept=[0,3] sh -c "exit 3"
print "unreached"
