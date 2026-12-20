type Plugin = module { export proc run_it(ok: Bool) [process, error] -> Result[Unit, Error] }
type Mismatch = module { export proc plain() [] -> Result[Unit, Error] }
let loaded = module.load(Path(args[0]))?
let child = loaded.require(Plugin)?
assert child.run_it(true) is Ok(_)
assert child.run_it(false) is Err(_)
assert loaded.require(Mismatch) is Err(_)
