let n: NonEmpty[Int] = [1, 2]
let m: NonEmpty[Int] = [x for x in n if x > 5]
print ${m.len()}
