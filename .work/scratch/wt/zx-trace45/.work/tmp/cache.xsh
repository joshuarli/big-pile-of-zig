pure identity(value: Str) -> Str { value }
let first = utils.cache(identity, ["same"]).require(Str)?
let second = utils.cache(identity, ["same"]).require(Str)?
assert first == second
