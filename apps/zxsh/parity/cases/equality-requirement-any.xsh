pure same(value) -> Bool { value == ["hi"] }
let bad: Any = ["hi"]
print ${same(bad)}
