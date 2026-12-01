pure same(value) -> Bool { value == ["hi"] }
pure forward(value) -> Bool { same(value) }
let bad: List[Str?] = [null]
print ${forward(bad)}
