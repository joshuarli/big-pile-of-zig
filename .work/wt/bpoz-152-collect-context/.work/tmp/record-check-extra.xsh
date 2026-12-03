type Counts = {n: Int, values: List[UInt] = [7]}
let raw: Record = {n: 4, values: [9], extra: true}
let c = raw.require(Counts)?
print $c.n ${c.values.len()}
