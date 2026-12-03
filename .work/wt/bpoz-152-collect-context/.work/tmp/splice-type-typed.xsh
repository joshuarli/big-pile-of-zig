let xs = collect { yield @[]; yield 3 }
let typed: List[Int] = xs
print ${typed.len()}
