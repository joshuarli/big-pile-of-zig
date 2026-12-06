let target = p"x"
fs.mknod(target, 1, 0o600)?
fs.mknod(target, "char", 0o600, major: "1")?
let _ = fs.makedev(1)
let _ = fs.dev_major("1")
let _ = fs.data_ranges(target, 1)?
