error Local = Bad(message: Str)
let _ = try { Err(Local.Bad("unknown"))? }
