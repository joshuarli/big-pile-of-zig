# Origin: archive.compress reading a FIFO to its end in Rust XSH 2c92eebef,
# as the staging-cancellation test in showcase/tests/test-archive-unpack.xsh
# feeds it: the read finishes when the writer closes.
run mkfifo source
let writer = spawn process.command_argv("sh", ["sh", "-c", "sleep 0.2; printf payload > source"])?
archive.compress(p"source", p"out.gz")
let status = wait writer?
print status.exited_with(0)
print archive.decompress_bytes(p"out.gz")?.utf8()?
p"out.gz".remove()
p"source".remove()
run sh -c "ls -a | sort"
