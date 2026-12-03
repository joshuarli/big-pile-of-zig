let x: List[Int] = if true { collect {} } else { collect { yield 2 } }
print ${x.len()}
