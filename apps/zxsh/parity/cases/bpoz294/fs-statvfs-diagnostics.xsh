let stats = fs.statvfs(p".")?
let _: Str = stats.type_magic
let _ = fs.fsync()?
let _ = fs.sync(p".")?
let _: Bool = stats.flags
