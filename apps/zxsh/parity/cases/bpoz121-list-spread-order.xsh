proc part(n: Int) [io] -> List[Int] { print ${n}; [n] }
let a = [@part(1), 2, @part(3)]
print ${a[0]} ${a[1]} ${a[2]}
let b: List[Int] = [1, @[]]
print ${b[0]}
