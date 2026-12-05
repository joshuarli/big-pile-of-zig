run sh -c "(trap 'echo grandchild > marker; exit 0' TERM; : > ready; while :; do :; done) & while [ ! -e ready ]; do :; done; trap 'wait; exit 5' TERM; kill -TERM \$PPID; wait"
print "unreachable"
