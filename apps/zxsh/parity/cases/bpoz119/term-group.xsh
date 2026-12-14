run sh -c "(trap 'echo grandchild > marker; exit 0' TERM; : > ready; while :; do :; done) & while [ ! -e ready ]; do :; done; trap 'while [ ! -e marker ]; do :; done; exit 5' TERM; kill -TERM \$PPID; while :; do :; done"
print "unreachable"
