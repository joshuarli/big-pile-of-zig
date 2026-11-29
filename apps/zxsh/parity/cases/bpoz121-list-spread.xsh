let a = [1, 2]
let b: List[Int] = [0, @a, 3, @[4, 5]]
print ${b[0]} ${b[2]} ${b[5]}
let x = [@a]
print ${x[1]}
