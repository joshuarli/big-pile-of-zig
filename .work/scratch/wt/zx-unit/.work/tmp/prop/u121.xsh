pure action(ok: Bool) -> Result[Unit] { if !ok { return Err(error.failure("bad")) } }
pure invoke(ok: Bool) -> Int { action(ok); 1 }
let bad = try { invoke(false) }
assert bad is Err(_)
assert invoke(true) == 1
