use kinds as k
let a: List[k.Kind] = [k.File, .Tree(2)]
print ${a.len()}
