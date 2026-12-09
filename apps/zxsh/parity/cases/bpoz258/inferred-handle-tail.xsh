# Origin: BPOZ-258, XSH 2c92eebef src/sema/check/types.rs:292-312 and tests/xsh/resource-ownership.xsh:625: a proc without a return annotation whose tail is a fallible Unit method on a handle parameter returns that Result instead of propagating it.
proc close_borrowed(root: FsRoot) [fs] { root.close() }
proc remove_path(target: Path) [fs] { target.remove() }
let root = fs.tempdir()?
print (close_borrowed(root) is Ok(_))
print (root.exists(p".") is Err(_))
let other = fs.tempdir()?
close_borrowed(other)
let dir = fs.tempdir()?
let base = dir.host_path()?
let file = fp"{base}/gone"
file.write("x")?
print (remove_path(file) is Ok(_))
print (remove_path(file) is Err(_))
