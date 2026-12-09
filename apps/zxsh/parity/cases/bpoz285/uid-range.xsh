if let Err(e) = user.by_uid(-1) { print $e.message }
let _ = user.by_uid(4294967296)?
