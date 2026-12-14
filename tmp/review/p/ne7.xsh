let xs: NonEmpty[Int] = [1, 2]
print "before"
let ys: NonEmpty[Int] = [x for x in xs if x > 5]
print (ys.len())
