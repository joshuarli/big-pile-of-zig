let counts: Result[Map[Str, Int]] = retry [] { {} }
let names: Result[List[Str]] = retry [] { [] }
assert counts?.len() == 0
assert names?.len() == 0
