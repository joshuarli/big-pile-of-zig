let x: List[Int] = if true { let a = collect {}; collect { yield 3 } } else { collect {} }
print ${x.len()}
