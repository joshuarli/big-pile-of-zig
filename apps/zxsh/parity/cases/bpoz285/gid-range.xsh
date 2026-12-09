if let Err(e) = group.by_gid(-1) { print $e.message }
let _ = group.by_gid(4294967296)?
