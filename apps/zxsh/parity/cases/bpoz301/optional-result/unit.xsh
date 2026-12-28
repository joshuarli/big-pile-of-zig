proc maybe_unit(flag: Bool) -> Result[Unit]? { if flag { Ok() } else { null } }
let yes: Result[Unit] = maybe_unit(true) ?? Ok()
print ${yes is Ok(_)}
print ${maybe_unit(false) == null}
