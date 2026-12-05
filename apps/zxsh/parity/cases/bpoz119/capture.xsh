let out = run.bytes sh -c "trap 'echo int > marker; exit 7' INT; kill -INT \$PPID; while :; do :; done"
print "unreachable ${out.len()}"
