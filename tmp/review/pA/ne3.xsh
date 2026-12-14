let n: NonEmpty[Int] = [1, 2]
let m: NonEmpty[Int] = [x + 1 for x in n]
print ${m.len()}
