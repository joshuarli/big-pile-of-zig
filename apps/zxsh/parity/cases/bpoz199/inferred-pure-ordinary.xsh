pure step(fail: Bool) -> Result[Unit] { if fail { return error.fail("stopped") } }
pure inferred(fail: Bool) { step(fail); Ok(1) }
print ${inferred(false)?} ${inferred(true) is Err(_)}
