type Plugin = module { export proc ready() [] -> Any }
let child = module.load(Path(args[0]))?.require(Plugin)?
assert json.encode(child.ready()) is Err(_)
