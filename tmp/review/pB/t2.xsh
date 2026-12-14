enum Item { Empty, Pair(Int, Str) }
let xs: List[Item] = [.Pair(1, "a"), .Empty]
print ${xs.len()}
