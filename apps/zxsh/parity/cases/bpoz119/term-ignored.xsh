run sh -c "trap '' TERM; kill -TERM \$PPID; while :; do :; done"
print "unreachable"
