let _ = fs.mounts(p"/")?
let _ = fs.mount_for()?
let m = fs.mount_for(p"/")?
let _: Int = m.filesystem
let _: Str = m.missing
