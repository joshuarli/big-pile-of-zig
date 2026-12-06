let target = p"x.txt"
let _ = fs.access(target, read: 1)?
let _ = fs.access(target, readable: true)?
fs.sync_path(target, mode: 1)?
fs.rename_exchange(target)?
fs.rename_noreplace(target, "y")?
let _ = fs.path_limits(target, 1)?
let _ = fs.tempdir_in("dir")?
