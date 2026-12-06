if let Err(e) = user.groups("root", primary_gid: -1) { print $e.message }
let _ = user.groups("definitely-missing-xsh-user", primary_gid: 4294967295)?
