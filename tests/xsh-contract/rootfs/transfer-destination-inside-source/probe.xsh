let root = fs.tempdir()?
let base = root.host_path()?
let src = fp"{base}/source"
src.mkdir()
fp"{src}/file".write("payload")
let dst = fp"{src}/copy"
let refused = fs.copy_tree(src, dst) is Err(_)
let no_copy = ! fp"{src}/copy/file".exists()?
p"effects/observed.txt".write(f"{refused}\n{no_copy}\n")
print $refused
print $no_copy
