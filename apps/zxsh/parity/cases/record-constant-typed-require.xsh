let config = {workers: 4}
let value: Int = config.get("workers")?.require(Int)?
print $value
