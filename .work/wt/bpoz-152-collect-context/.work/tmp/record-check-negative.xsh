type Counts = {n: Int, values: List[UInt] = [7]}
let raw: Record = {values: [-1], n: 4}
let c = raw.require(Counts)?
print $c.n ${c.values.len()}
