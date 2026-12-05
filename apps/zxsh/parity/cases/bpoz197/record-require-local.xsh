type Name = {name: Str}
let record: Record = {name: "demo"}
print ${record.require(Name)?.name}
