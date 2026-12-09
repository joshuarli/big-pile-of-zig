defer { print "cleanup" }
let child = spawn run sh -c "trap 'echo handle-forwarded; exit 7' INT; sleep 0.1; kill -INT \$PPID; sleep 0.5 & wait" ?
let outcome = process.wait_timeout([child], 2s)?
print "unreachable"
