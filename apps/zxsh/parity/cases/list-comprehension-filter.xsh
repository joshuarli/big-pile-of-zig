proc source() [io] -> List[Int] { print "source"; [1, 2, 3, 4] }
proc keep(n: Int) [io] -> Bool { print f"keep {n}"; n % 2 == 0 }
proc item(n: Int) [io] -> Int { print f"item {n}"; n * 10 }
let values = [item(n) for n in source() if keep(n)]
print ${values.len()} ${values[0]} ${values[1]}
let empty = [n for n in [1, 3] if n % 2 == 0]
print ${empty.len()}
let n = 99
let nested = [n * 2 for n in [1, 2, 3] if n > 1 and n < 3]
print $n ${nested.len()} ${nested[0]}
