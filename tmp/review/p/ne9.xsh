let xs: NonEmpty[Int] = [1, 2]
print "before"
let ys: NonEmpty[Int] = [y for x in xs for y in []]
print (ys.len())
