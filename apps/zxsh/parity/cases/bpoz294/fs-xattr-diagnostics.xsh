let target = p"x.txt"
let _ = fs.xattr_get(target, 1)?
fs.xattr_set(target, "user.a", "text")?
let _ = fs.xattr_list(target, follow: true)?
fs.xattr_remove(target)?
fs.xattr_set(target, "user.a", b"x", mode: 1)?
