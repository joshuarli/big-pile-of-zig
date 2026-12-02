let config = {workers: 4}
let field = "workers"
let value: Int = config.get(field)?.require(Int)?
print $value
