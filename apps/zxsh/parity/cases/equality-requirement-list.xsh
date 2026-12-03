pure same(value) -> Bool { value == ["hi"] }
let present: List[Str] = ["hi"]
let optional: List[Str]? = ["hi"]
print ${same(present)}
print ${same(optional)}
