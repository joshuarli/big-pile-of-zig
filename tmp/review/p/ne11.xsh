let xs: NonEmpty[Int] = [1, 2]
var ys = [x for x in xs]
ys = [x for x in ys if x > 1]
print (ys.len())
