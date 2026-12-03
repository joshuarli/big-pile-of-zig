pure size(xs: List[Int]) -> Int { xs.len() }
print ${size(if true { collect {} } else { collect { yield 2 } })}
