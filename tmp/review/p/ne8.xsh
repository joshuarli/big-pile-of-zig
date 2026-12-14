let xs: List[Int] = []
print "before"
let ys: NonEmpty[Int] = [x for x in xs]
print (ys.len())
