if let Err(e) = user.groups("a\u{0}b") { print $e.message }
let _ = user.lookup("a\u{0}b")?
