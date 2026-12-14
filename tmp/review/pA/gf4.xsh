pure sel(value) -> Int { if value != null { value.x + 1 } else { 0 } }
let r: {x: Int}? = null
print ${sel(r)}
