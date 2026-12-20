type Labeled = module { export pure reported() -> Str }
let file = p"fail.xsh"
let missing = module.load(file)
assert missing is Err(is NotFound)
p"absent".write("first")?
let state = module.load(file)?.require(Labeled)?
p"absent".write("second")?
print state.reported()
print module.load(file)?.require(Labeled)?.reported()
