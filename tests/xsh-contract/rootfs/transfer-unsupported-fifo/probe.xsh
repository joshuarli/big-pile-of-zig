let root = fs.tempdir()?
let base = root.host_path()?
let src = fp"{base}/source"
src.mkdir()
fp"{src}/readonly".write("read-only bytes")
fp"{src}/readonly".chmod(0o444)
fs.mkfifo(fp"{src}/pipe", 0o600)?
let dst = fp"{base}/destination"
let refused = fs.copy_tree(src, dst) is Err(_)
let no_fifo = ! fp"{dst}/pipe".exists()?
let retained = fp"{src}/readonly".read_text()? == "read-only bytes"
p"effects/observed.txt".write(f"{refused}\n{no_fifo}\n{retained}\n")
print $refused
print $no_fifo
print $retained
