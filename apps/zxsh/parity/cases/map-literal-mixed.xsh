let name = "beta"
let inferred = {[name]: 2, alpha: 1, "literal.dot": 3}
assert inferred.keys() == ["alpha", "beta", "literal.dot"]
let constants: Map[Int] = {alpha: 1, beta: 2}
var combined = {...constants, [name]: 4, alpha: 5, ["alpha"]: 6}
let alias = combined
combined["alpha"] = 99
assert alias.get("alpha")? == 6
assert constants.get("alpha")? == 1
assert combined.get("beta")? == 4
let spread_only: Map[Int] = {...constants}
assert spread_only == constants
let nested: Map[List[Str]] = {empty: [], [name]: ["value"]}
assert nested.get("empty")? == []
print "ok"
