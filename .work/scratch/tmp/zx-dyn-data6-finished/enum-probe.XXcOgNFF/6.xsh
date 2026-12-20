use kinds as k
let value = k.Tree(3)
print (value is .Tree(_)) (value is .Tree(3)) (value is .Tree(4)) (k.File is .Tree(_))
