type Counts = {n: Int, values: List[UInt] = [7]}
let raw: Record = {values: [9]}
let c = raw.require(Counts)?
print $c.n ${c.values.len()}
