type Counts = {values: List[UInt]}
let raw: Record = {values: [3]}
let c = raw.require(Counts)?
print ${c.values[0] == 3}
