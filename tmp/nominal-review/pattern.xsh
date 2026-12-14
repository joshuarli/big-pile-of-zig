nominal type Package = {id: Str}
let raw: Any = {id: "forged"}
if raw is Package { let value: Package = raw; print $value.id }
