on TERM [process, io, error] { run touch hook-ready; print "hook"; exit 42 }
defer { print "outer" }
run sh -c "trap 'if test -e hook-ready; then echo after; else echo before; fi; exit 0' TERM; kill -TERM \$PPID; while :; do :; done"
