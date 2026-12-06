if let Err(e) = group.by_gid(987654) { print $e.message }
let _ = group.by_gid(987654)?
