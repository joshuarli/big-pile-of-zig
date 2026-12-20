type Object = Map[Str, Any]
pure unavailable(name: Str) -> Object { {repository: name, default_branch: null} }
let object = unavailable("demo")
assert object["repository"].require(Str)? == "demo"
assert object["default_branch"] == null
