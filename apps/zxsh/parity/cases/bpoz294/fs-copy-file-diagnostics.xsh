let target = p"x"
let _ = fs.copy_file(target)?
let _ = fs.copy_file(target, target, sparse: true)?
let _ = fs.copy_file(target, target, mode: "0o600")?
let _ = fs.copy_file(target, target, clobber: true)?
let r = fs.copy_file(target, target)?
let _: Str = r.bytes
let _: Int = r.reflink_error
