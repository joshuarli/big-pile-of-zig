use kinds as k
let value = k.Tree(3)
let any: Any = value
print (any is .Tree(_))
