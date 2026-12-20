pure bump(row, step) { var copy = row; copy.n += step; copy }
let n: UInt = 5
let res = bump({n: 2}, 2)
print $res.n
