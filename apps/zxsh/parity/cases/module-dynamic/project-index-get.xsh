type ProjectionNamedGet = module { export pure get(value: Str) -> Str }
p"getter.xsh".write_atomic("##! User callable with a builtin method spelling.\n## Formats the supplied value.\nexport pure get(value: Str) -> Str { f\"user:{value}\" }\n")
let loaded = module.load(p"getter.xsh")?.require(ProjectionNamedGet)?
assert loaded.get("workers") == "user:workers"
let getter = loaded["get"]
assert getter.call("workers") == "user:workers"
