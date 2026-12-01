let value: Str? = "ready"
let available = value != null
let recovered = try { assert available; let checked: Str = value; checked }
print ${recovered ?? "missing"}
