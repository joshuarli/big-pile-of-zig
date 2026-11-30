let value: Str? = "ready"
let available = value != null
pure later() -> Str { guard available else { return "missing" }; value }
print ${later()}
