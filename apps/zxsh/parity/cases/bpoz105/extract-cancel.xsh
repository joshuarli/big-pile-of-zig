# Origin: archive.extract canceled by SIGTERM in Rust XSH 2c92eebef: the
# budget polls the signal between reads, so the extraction blocked on a
# FIFO fails with ArchiveError.Canceled once input resumes, removes its
# staging directory, publishes no destination, and the unhandled failure
# ends the script with status 3.
run mkfifo fifo
run sh -c "mkdir -p src && head -c 3000000 /dev/zero > src/a.bin && touch -t 200001010000 src/a.bin && tar cf big.tar -C src a.bin && rm -rf src"
run sh -c "(exec > fifo; head -c 1000000 big.tar; sleep 1; tail -c +1000001 big.tar) > /dev/null 2>&1 &"
run sh -c r"(sleep 0.4; kill -TERM $PPID) > /dev/null 2>&1 &"
archive.extract(p"fifo", p"out", .Tar)
print "unreached"
