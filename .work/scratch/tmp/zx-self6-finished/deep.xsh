pure descend(n: Int, label = false) -> Bool { if n == 0 { label } else { descend(n - 1) } }
print ${descend(100001, true)}
