# Origin: archive.compress canceled by SIGTERM in Rust XSH 2c92eebef: the
# read of a FIFO source polls the signal between buffers, so the call fails
# with ArchiveError.Canceled, publishes no output, and the unhandled failure
# ends the script with status 3.
run mkfifo fifo
run sh -c "(exec > fifo; head -c 1000000 /dev/zero; sleep 1; head -c 1000000 /dev/zero) > /dev/null 2>&1 &"
run sh -c r"(sleep 0.4; kill -TERM $PPID) > /dev/null 2>&1 &"
archive.compress(p"fifo", p"out.gz")
print "unreached"
