pure descend(n: Int, a = true, b = false) -> Bool { if n == 0 { a and ! b } else { descend(n - 1) } }
print ${descend(3, false, true)}
