run --timeout=30s sh -c "trap 'echo term > marker; exit 7' TERM; kill -TERM \$PPID; while :; do :; done"
print "unreachable"
