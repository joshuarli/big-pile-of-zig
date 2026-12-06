if let Err(e) = user.lookup("definitely-missing-xsh-user") { print $e.message }
let _ = user.lookup("definitely-missing-xsh-user")?
